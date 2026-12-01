#!/usr/bin/env python3
"""
build-song-catalog.py — one catalog of the songs collected for the chord
reader: their titles and what is known about each, for the app to connect
and recommend songs by.

WHY: the blog lists and songbook pages gathered to train the chord reader
name some 1,300 songs, with keys, English titles, composers, songbook
numbers and scripture lines. Each source says part of it, in its own
spelling. Merged, they are what the 찬양 tab needs to say "this song is
also called …", "its 원키 is …", "these share a composer".

THE DATA STAYS OUT OF GIT. The repository is public: no song titles,
songbook or blog names, URLs or score content may be committed. So:
  • which sources to read, and their names, are in a config kept beside
    the pages (default: $SOLAPRAISE_TESTDATA/catalog/sources.json);
  • the catalog is written to Resources/song-catalog.json, which is
    gitignored and bundled into the app when present (SongCatalog.swift);
  • a review of every merge and every dropped line goes beside the config.

Steps (Tools/build-song-catalog.sh runs all three):
  python3 -I Tools/build-song-catalog.py pages CONFIG > pages.tsv
  /tmp/catalog-heads pages.tsv > heads.jsonl      (Tools/catalog-page-heads.swift)
  python3 -I Tools/build-song-catalog.py build CONFIG [OUT]
  python3 -I Tools/build-song-catalog.py videos CONFIG [OUT]
      (the channels' videos, read again and put into the catalog as it
       stands — Tools/build-video-index.sh; `build` puts in the ones last
       read by itself)
  python3 -I Tools/build-song-catalog.py themes CONFIG [OUT]
      (what Claude read each song to be about, and how — the answers of
       Tools/judge-song-themes.py as they stand, put into the catalog as
       it stands; `build` puts them in by itself)

Sealed test pages (split.json) are not sent to OCR again; the titles read
from them earlier are used as they were. Chords come from the Claude
drafts only as features — a key, a vocabulary — never as a chart.
"""

import csv
import glob
import json
import os
import re
import sys
import unicodedata
from collections import Counter, defaultdict

csv.field_size_limit(1 << 30)

# ---------------------------------------------------------------------------
# Config

def load_config(path):
    with open(os.path.expanduser(path), encoding="utf-8") as f:
        config = json.load(f)
    root = os.path.expanduser(config["root"])
    config["_root"] = root
    config["_dir"] = os.path.dirname(os.path.abspath(os.path.expanduser(path)))
    return config


def at(config, rel):
    return os.path.join(config["_root"], rel)


def sealed(config):
    """Song groups sealed on the blogs, and page files sealed per book."""
    with open(at(config, config["split"]), encoding="utf-8") as f:
        split = json.load(f)
    groups = set(split.get("sealed_groups", []))
    pages = defaultdict(set)
    for key, book in split.get("songbook_sealed", {}).get("books", {}).items():
        pages[key] = set(book.get("pages", []))
    return groups, pages


def read_list(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def manifest(config, blog):
    path = os.path.join(at(config, blog["pages"]), "manifest.tsv")
    return read_list(path) if os.path.exists(path) else []

# ---------------------------------------------------------------------------
# pages: what to send to OCR

def cmd_pages(config):
    groups, sealed_pages = sealed(config)
    out = []
    for blog in config["blogs"]:
        first = {}
        for row in manifest(config, blog):
            if row.get("kind") != "image" or row.get("status") != "ok":
                continue
            if row["song_group"] in groups:
                continue
            post = row["post_id"]
            if post not in first or row["file"] < first[post]:
                first[post] = row["file"]
        for post, rel in sorted(first.items(), key=lambda kv: int(kv[0])):
            stem = os.path.splitext(os.path.basename(rel))[0].split("_")[0]
            out.append((f"{blog['head_prefix']}{post}-{stem}", os.path.join(at(config, blog["pages"]), rel)))
    for book in config["books"]:
        pattern = re.compile(book["file"])
        for name in sorted(os.listdir(at(config, book["pages"]))):
            if not pattern.match(name) or name in sealed_pages.get(book["sealed_key"], set()):
                continue
            stem = os.path.splitext(name)[0]
            out.append((f"{book['head_prefix']}{stem}", os.path.join(at(config, book["pages"]), name)))
    for name, path in out:
        print(f"{name}\t{path}")


# ---------------------------------------------------------------------------
# Chords: a key and a vocabulary, from the Claude drafts

LETTER = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
MAJOR_NAMES = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
MINOR_NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "G#", "A", "Bb", "B"]
CHORD = re.compile(r"^([A-G])([#b♯♭]?)(.*)$")


def parse_chord(text):
    """(root, quality, tags) or None. quality: maj, min, dim, aug, sus, pow."""
    text = text.strip().replace("♯", "#").replace("♭", "b")
    main = text.split("/")[0]
    m = CHORD.match(main)
    if not m:
        return None
    root = (LETTER[m.group(1)] + (1 if m.group(2) == "#" else -1 if m.group(2) == "b" else 0)) % 12
    rest = m.group(3)
    tags = set()
    if "/" in text:
        tags.add("slash")
    low = rest.lower()
    if low.startswith(("maj", "ma7", "m7+", "△", "^")) or low.startswith("M"):
        quality = "maj"
        if "7" in low or "9" in low:
            tags.add("maj7")
    elif low.startswith("dim") or low.startswith("°") or low.startswith("o"):
        quality = "dim"
        tags.add("dim")
    elif low.startswith("aug") or low.startswith("+"):
        quality = "aug"
        tags.add("aug")
    elif rest.startswith("m") and not rest.startswith("maj"):
        quality = "min"
        if "7" in rest and "maj7" not in low and "m7b5" not in low:
            tags.add("m7")
        if "b5" in low or "ø" in low:
            tags.add("dim")
    elif low.startswith("sus"):
        quality = "sus"
        tags.add("sus")
    else:
        quality = "maj"
        if low.startswith("7") or low.startswith("9") or low.startswith("13"):
            tags.add("7")
    if "sus" in low:
        tags.add("sus")
    if "add" in low or low.startswith("2") or low.startswith("6"):
        tags.add("add")
    return root, quality, tags


# Major-key degrees by semitone above the tonic and triad quality.
DEGREE = {
    (0, "maj"): "I", (2, "min"): "ii", (4, "min"): "iii", (5, "maj"): "IV", (7, "maj"): "V",
    (9, "min"): "vi", (11, "dim"): "vii°", (10, "maj"): "bVII", (8, "maj"): "bVI", (5, "min"): "iv",
    (2, "maj"): "II", (4, "maj"): "III", (9, "maj"): "VI", (11, "maj"): "VII", (3, "maj"): "bIII",
    (0, "min"): "i", (7, "min"): "v", (1, "maj"): "bII",
    (0, "sus"): "I", (5, "sus"): "IV", (7, "sus"): "V", (2, "sus"): "ii", (9, "sus"): "vi",
}
WEIGHT = {"I": 3.0, "IV": 2.0, "V": 2.2, "vi": 1.4, "ii": 1.3, "iii": 0.8, "vii°": 0.4,
          "bVII": 0.3, "II": 0.3, "III": 0.2, "VI": 0.1, "iv": 0.2}


def key_of(chords):
    """The major key whose degrees explain the chords best, else None —
    and whether the song sits in its relative minor."""
    parsed = [p for p in (parse_chord(c) for c in chords) if p]
    if len(parsed) < 4:
        return None
    best = None
    for tonic in range(12):
        score = 0.0
        for i, (root, quality, _) in enumerate(parsed):
            degree = DEGREE.get(((root - tonic) % 12, quality))
            score += WEIGHT.get(degree, -1.0)
        first = DEGREE.get(((parsed[0][0] - tonic) % 12, parsed[0][1]))
        last = DEGREE.get(((parsed[-1][0] - tonic) % 12, parsed[-1][1]))
        if first == "I":
            score += 4
        if last == "I":
            score += 4
        if first == "vi" and last == "vi":
            score += 3
        if best is None or score > best[0]:
            best = (score, tonic)
    tonic = best[1]
    counts = Counter(DEGREE.get(((r - tonic) % 12, q)) for r, q, _ in parsed)
    first = DEGREE.get(((parsed[0][0] - tonic) % 12, parsed[0][1]))
    last = DEGREE.get(((parsed[-1][0] - tonic) % 12, parsed[-1][1]))
    minor = first == "vi" and last == "vi" and counts["vi"] >= counts["I"]
    return ((tonic + 9) % 12, True) if minor else (tonic, False)


def key_name(key):
    tonic, minor = key
    return (MINOR_NAMES[tonic] + "m") if minor else MAJOR_NAMES[tonic]


def parse_key(text):
    """'G', 'Bb', 'F#m', 'Ebm' → (tonic, minor)."""
    m = re.match(r"^([A-G])([#b♯♭]?)(m?)$", text.strip())
    if not m:
        return None
    tonic = (LETTER[m.group(1)] + (1 if m.group(2) in "#♯" and m.group(2) else -1 if m.group(2) in ("b", "♭") else 0)) % 12
    return tonic, m.group(3) == "m"


def signature(chords, key):
    """Degrees used (share), flavour tags and a level, in the key given."""
    parsed = [p for p in (parse_chord(c) for c in chords) if p]
    if not parsed or key is None:
        return None
    tonic = key[0] if not key[1] else (key[0] + 3) % 12   # read minor songs in their relative major
    degrees = Counter()
    tags = Counter()
    distinct = set()
    for (root, quality, t), raw in zip(parsed, [c for c in chords if parse_chord(c)]):
        degree = DEGREE.get(((root - tonic) % 12, quality), "other")
        degrees[degree] += 1
        for tag in t:
            tags[tag] += 1
        distinct.add(raw.split("/")[0].replace("♯", "#").replace("♭", "b"))
    total = sum(degrees.values())
    borrowed = sum(degrees[d] for d in ("bVII", "bVI", "iv", "bIII", "bII", "i", "v"))
    secondary = sum(degrees[d] for d in ("II", "III", "VI", "VII"))
    flavours = sorted(t for t, n in tags.items() if n >= 2 or t in ("dim", "aug"))
    if borrowed >= 2:
        flavours.append("borrowed")
    if secondary >= 2:
        flavours.append("secondary")
    rich = {"maj7", "dim", "aug", "borrowed", "secondary"} & set(flavours)
    level = "easy" if len(distinct) <= 7 and not rich else "rich" if len(rich) >= 2 or len(distinct) > 14 else "medium"
    order = ["I", "ii", "iii", "IV", "V", "vi", "vii°", "II", "III", "VI", "VII", "bVII", "bVI", "iv", "bIII", "bII", "i", "v", "other"]
    shares = {d: round(degrees[d] / total, 2) for d in order if degrees[d]}
    return {"degrees": shares, "flavours": flavours, "distinct": len(distinct), "level": level}


# ---------------------------------------------------------------------------
# Text

def norm(text):
    """What makes two spellings one title — the app's
    SongSearchSuggestions.normalised: lowercased, no spacing, no punctuation."""
    text = unicodedata.normalize("NFC", text).lower()
    return "".join(c for c in text if not c.isspace() and not unicodedata.category(c).startswith("P"))


def hangul(text):
    return sum(1 for c in text if "가" <= c <= "힣")


def latin(text):
    return sum(1 for c in text if c.isascii() and c.isalpha())


def spaced(text):
    return " " in text.strip()


def tidy(text):
    return re.sub(r"\s+", " ", text).strip(" \t-_·,./|│")


# A key list after a title: 「F G* Ab A」「D-E, E-F*」「D->A」「D, Eb」.
KEY_TOKEN = r"[A-G](?:b|#|♭|♯)?m?\*?"
KEY_RUN = re.compile(r"(?<![A-Za-z가-힣])(?:" + KEY_TOKEN + r"(?:\s*(?:->|-|→|~)\s*" + KEY_TOKEN + r")*)"
                     r"(?:\s*,?\s+(?:" + KEY_TOKEN + r"(?:\s*(?:->|-|→|~)\s*" + KEY_TOKEN + r")*))*"
                     r"(?=\s|$|악보|│|/|,|코드)")
HYMN = re.compile(r"(?:새\s*찬송가|찬송가|hymn)\s*(\d{1,3})\s*장?", re.I)
VERSION = re.compile(r"\s*(?:\(|_|\s)([^()_]*?)\s*(?:ver\.?|버전|version)\s*\)?(?:\s*\(([^)]*)\))?\s*$", re.I)
NOTE_WORDS = ("후렴", "piano", "string", "key up", "키업", "화음", "편곡", "인트로", "intro", "일본어", "영어",
              "가사", "리드시트", "추천", "orig", "eng", "pdf", "png", "크리스마스", "성탄", "up", "church")
LANGUAGES = ("일본어", "영어", "중국어", "인도네시아어", "스페인어", "브라질어", "포르투갈어", "러시아어", "태국어", "베트남어")
HYMN_WORDS = ("찬송가", "새찬송가", "hymn", "통일찬송가")
# A team's name ends in what it is. 「교회」 only on a short name: 「빛나는
# 작은 교회」 is a song.
ARTIST_PATTERN = re.compile(r"(?:워십|worship|ministry|미니스트리|선교단|선교회|찬양단|공동체|community|밴드|band|"
                            r"music|뮤직|싱어즈|singers|콰이어|choir)$|^\S{1,4}(?:교회|church)$", re.I)
SURNAMES = set("김이박최정강조윤장임한오서신권황안송류유전홍고문양손배백허남심노하곽성차주우구민진나지엄원천방공현함변염여추도소석선설마길연위표명기반라왕금옥육인맹제모탁국어은편용예경봉")
COMPOUND_SURNAMES = {"남궁", "황보", "제갈", "선우", "독고", "사공", "서문"}
ORG_NAME = re.compile(r"(?:선교회|선교단|교회|워십|공동체|미니스트리|학생회|찬양단|모임|위원회|공회)$")


def keys_in(text):
    """Key tokens: [(name, original?)] — 「E-F」 counts both."""
    out = []
    for token in re.findall(KEY_TOKEN, text):
        star = token.endswith("*")
        name = token.rstrip("*").replace("♭", "b").replace("♯", "#")
        if parse_key(name):
            out.append((name, star))
    return out


def outside_split(text, mark):
    """Split on `mark` outside parentheses: 「A(B + C) + D」 is two parts."""
    parts, depth, current = [], 0, ""
    for c in text:
        depth += c == "("
        depth -= c == ")" and depth > 0
        if c == mark and depth == 0:
            parts.append(current)
            current = ""
        else:
            current += c
    return parts + [current]


def is_note(piece):
    lower = piece.lower()
    return (lower.startswith(NOTE_WORDS) or lower.startswith(("ver", "feat", "guest", "with ", "vocal", "official", "kor sub",
                                                              "mr", "lyric", "chord", "key"))
            or piece.endswith(("버전", " 인도", "인도)", " ver", " ver.")) or piece in LANGUAGES or piece == "*" or "박자" in piece
            or bool(re.fullmatch(r"[\d/ ]+|\d+중창?", piece)) or " 역" in piece or "|" in piece)


def artist_or_title(piece, known_artists, head_is_latin=False):
    """What stands beside a title — in parentheses, after them, after 「_」:
    a team, a language, a note, a hymn, or the song's other title."""
    piece = tidy(re.sub(r"^(?:부제|원제)\s*[:：]\s*", "", tidy(piece)))
    if not piece:
        return None, None
    if HYMN.search(piece) or piece.lower() in HYMN_WORDS:
        return "hymn", piece
    if is_note(piece):
        return "note", piece
    if norm(piece) in known_artists or ARTIST_PATTERN.search(piece):
        return "artist", piece
    if latin(piece) >= 3 and not hangul(piece):
        return "english", piece
    return "alt", piece


def blog_title_parts(post_title, category_key=None, known_artists=frozenset()):
    """A post's title read as its songs (a medley is several, each with its
    own second titles), the key list, and who and what else it names."""
    text = unicodedata.normalize("NFC", post_title)
    # 「[악보] 가나다」「[축복송] 가나다」: the blog's tag, not the song.
    text = re.sub(r"^\s*\[[^\]]*\]\s*", "", text)
    # 「가나다 4/4」: a time signature; 「가나다 Key up &」: a note.
    text = re.sub(r"\s+\d{1,2}/\d{1,2}\s*$", "", text)
    text = re.sub(r"\s+key\s*up\b.*$", "", text, flags=re.I)
    # 「가나다/라마바」: two songs, as 「+」 would join them.
    text = re.sub(r"(?<=[가-힣])/(?=[가-힣])", "+", text)
    hymn = None
    m = HYMN.search(text)
    if m:
        hymn = int(m.group(1))
    # Everything after the first 악보/│ or a key run is the post's own notes.
    cut = re.split(r"\s*(?:│|\|)\s*|\s+악보|\s+/\s+|코드\s*악보", text)[0]
    keys = []
    for found in KEY_RUN.finditer(cut):
        before = cut[:found.start()]
        if hangul(before) + latin(before) >= 2:
            keys = keys_in(found.group(0))
            cut = cut[:found.start()]
            break
    cut = re.sub(r"^\s*성탄\s*(?:악보|찬양)\s*", "", cut)
    m = re.match(r"^(.*[가-힣])([A-G][b#]?(?:\s*,\s*[A-G][b#]?)*)\s*$", cut)
    if m:  # 「가나다라마바F」: a key written onto the title.
        keys = keys or keys_in(m.group(2))
        cut = m.group(1)
    lead = re.match(r"^\s*(\d{1,3})\s+(?=[가-힣])", cut)
    if lead:  # 「144 가나다 노래」: a hymn's number first.
        hymn = hymn or int(lead.group(1))
        cut = cut[lead.end():]
    cut = HYMN.sub(" ", cut)
    shared_artists, notes = [], []
    # 「… 가나 다라 Ver.」「…가나다ver」「_가나(ABC Ver.)」:
    # the word or two before 「ver」 are who.
    m = re.search(r"[\s_(]*([^\s()_+]+)\s*\(?\s*(?<![A-Za-z])(?:ver\.?|버전|version)\s*\)?(?:\s*\(([^)]*)\))?\s*$", cut, re.I)
    if m:
        who, start = m.group(1), m.start()
        two = re.search(r"([^\s()_+]+)\s+" + re.escape(who) + r"\s*$", cut[:m.start(1) + len(who)])
        if two and norm(two.group(1) + who) in known_artists:
            who, start = two.group(1) + " " + who, two.start()
        if not is_note(who):
            shared_artists.append(who)
        if m.group(2):
            kind, value = artist_or_title(m.group(2), known_artists)
            if kind == "artist":
                shared_artists.append(value)
        cut = cut[:start]
    # 「_가나다」「_찬송가 621」「_가나다 버전」: after an underscore.
    pieces = cut.split("_")
    cut = pieces[0]
    for extra in pieces[1:]:
        kind, value = artist_or_title(re.sub(r"\s*(?:버전|편곡)$", "", extra), known_artists)
        if kind in ("artist", "alt", "english"):
            shared_artists.append(value)
    songs = []
    for part in outside_split(cut, "+"):
        part = tidy(part)
        if not part:
            continue
        song = {"title": None, "alts": [], "english": [], "artists": []}
        medley_extra = []
        head = part[:part.index("(")] if "(" in part else part
        for inner in re.findall(r"\(([^()]*)\)", part):
            for piece in re.split(r"\s*,\s*", inner):
                piece = tidy(piece)
                if piece.startswith("+"):
                    medley_extra.append(tidy(piece[1:]))
                    continue
                kind, value = artist_or_title(piece, known_artists)
                if kind == "hymn":
                    found = HYMN.search(value)
                    hymn = hymn or (int(found.group(1)) if found else 0)
                elif kind == "note":
                    notes.append(value)
                elif kind == "artist":
                    song["artists"].append(value)
                elif kind == "english":
                    song["english"].append(value)
                elif kind == "alt":
                    song["alts"].append(value)
        after = tidy(part[part.rindex(")") + 1:]) if ")" in part else ""
        after = tidy(re.sub(KEY_TOKEN + r"(?:\s*,\s*" + KEY_TOKEN + r")*\s*$", "", after)) if after else ""
        title = tidy(re.sub(r"\(.*$", "", head))
        if after:
            kind, value = artist_or_title(after, known_artists)
            if kind == "alt" and len(after.split()) == 1 and hangul(after) <= 4:
                kind = "artist"   # 「홍길동」: one short word after the title is who
            if kind == "alt" and latin(title) >= 3 and not hangul(title):
                # 「New Song(…) 새 노래 한 곡」: the Korean title after.
                song["english"].append(title)
                title = value
            elif kind in ("alt", "english", "artist"):
                song[{"alt": "alts", "english": "english", "artist": "artists"}[kind]].append(value)
            elif kind == "note":
                notes.append(value)
        # 「가나다라마바-가나다팀」: a team after a dash.
        m = re.match(r"^(.*[가-힣])\s*-\s*([^\s-][^-]*)$", title)
        if m and hangul(m.group(1)) >= 3:
            title = tidy(m.group(1))
            song["artists"].append(tidy(m.group(2)))
        # 「가나다라&마바사아」: two Korean titles.
        bits = [tidy(b) for b in title.split("&")]
        if len(bits) > 1 and all(hangul(b) >= 2 for b in bits):
            songs += [{"title": b, "alts": [], "english": [], "artists": []} for b in bits]
        else:
            song["title"] = title
            songs.append(song)
        songs += [{"title": t, "alts": [], "english": [], "artists": []} for t in medley_extra if t]
    for song in songs:
        song["title"], english = split_scripts(song["title"])
        if english:
            song["english"].append(english)
    songs = [s for s in songs if s["title"] and hangul(s["title"]) + latin(s["title"]) >= 2
             and not re.fullmatch(r"[0-9a-f]{16,}", s["title"])]
    if not keys and category_key:
        keys = [(category_key, False)]
    return {"songs": songs, "artists": [tidy(a) for a in shared_artists if tidy(a)],
            "notes": notes, "hymn": hymn, "keys": keys}


def split_scripts(title):
    """「새벽 별 노래 Morning Star Song」: the Korean title, and the
    English one beside it. A title in one script is left whole."""
    title = tidy(title)
    if hangul(title) < 2 or latin(title) < 3:
        return title, None
    m = re.match(r"^([A-Za-z][A-Za-z ,.'’!?-]*?)\s+([가-힣].*)$", title)
    if m and latin(m.group(1)) >= 3:
        return tidy(m.group(2)), tidy(m.group(1))
    m = re.match(r"^(.*[가-힣][^A-Za-z]*?)\s+([A-Za-z][A-Za-z ,.'’!?-]*)$", title)
    if m and latin(m.group(2)) >= 3:
        return tidy(m.group(1)), tidy(m.group(2))
    return title, None


# ---------------------------------------------------------------------------
# Page heads: title, English title, credits, scripture

BIBLE_ABBR = ("창 출 레 민 신 수 수 삿 룻 삼상 삼하 왕상 왕하 대상 대하 스 느 에 욥 시 잠 전 아 사 렘 애 겔 단 호 욜 암 옵 욘 "
              "미 나 합 습 학 슥 말 마 막 눅 요 행 롬 고전 고후 갈 엡 빌 골 살전 살후 딤전 딤후 딛 몬 히 약 벧전 벧후 "
              "요일 요이 요삼 유 계 시편 이사야 요한복음 마태복음 로마서 에베소서 빌립보서 히브리서 요한계시록").split()
REF = r"(?:" + "|".join(sorted(set(BIBLE_ABBR), key=len, reverse=True)) + r")\s*\d{1,3}(?:\s*[:：]\s*\d{1,3}(?:\s*[-~]\s*\d{1,3})?(?:\s*,\s*\d{1,3}(?![:\d]))*)?\s*(?:편|장)?"
SCRIPTURE = re.compile(r"^\s*" + REF + r"(?:\s*[,;]\s*" + REF + r")*\s*$")
# A chapter and verse anywhere in a line — the book is checked by apply_bible.
PASSAGE_HINT = re.compile(r"(?<![가-힣])[가-힣]{1,7}\s*(?:[A-Za-z]+\.?\s*)?\d{1,3}\s*[:：]\s*\d{1,3}")
CHORDISH = re.compile(r"^[A-G][#b♯♭]?[a-zA-Z0-9+°ø△/#♯♭()]*$")
NOISE = re.compile(r"(?:https?:|www\.|\.com|transcrib|scored|arranged|arr\.|편곡|score\b|"
                   r"^intro|^verse|^chorus|^bridge|^outro|^interlude|^pre|^tag\b|=|♩|capo|copyright|ccli|©|adm\.|"
                   r"all rights|\[|\]|^\d+$)", re.I)
CREDIT = re.compile(r"(?:words?\s*(?:&|and)?\s*music\s*by|music\s*by|words\s*by|lyrics\s*by|written\s*by|"
                    r"작사\s*/?\s*작곡|작사|작곡|곡\s*:|글\s*:)\s*[:：]?\s*", re.I)


def centred(line):
    centre = line["x"] + line["w"] / 2
    return abs(centre - 0.5) < 0.09 and line["x"] > 0.12


def is_chord_line(text):
    tokens = text.replace(",", " ").split()
    return bool(tokens) and all(CHORDISH.match(t) or (len(t) <= 2 and not hangul(t)) for t in tokens)


def name_like(text):
    """A composer's or translator's name — 「Jane Doe & John Roe」
    「홍길동」「가나선교회」 — not a title, not a lyric."""
    if hangul(text) and not latin(text):
        # 「홍길동」「가나선교회」 — not 「노 -래하며」, a lyric's syllables.
        if re.search(r"[-~°]", text) or len(text.split()) > 2:
            return False
        compact = text.replace(" ", "")
        if ORG_NAME.search(compact):
            return True
        if len(text.split()) != 1:
            return False
        if compact[:2] in COMPOUND_SURNAMES:
            return 3 <= len(compact) <= 4
        return 2 <= len(compact) <= 3 and compact[0] in SURNAMES
    words = re.findall(r"[A-Za-z][A-Za-z.'-]*", text)
    if not words or hangul(text):
        return False
    if "&" in text or " and " in text or "," in text:
        return all(w[0].isupper() or w.lower() in ("and", "jr.", "jr", "de", "van", "von") for w in words)
    lower_words = [w for w in words if w[0].islower()]
    return 2 <= len(words) <= 4 and not lower_words


def read_head(lines, number_title=False, number=None):
    """From one page's head lines (with x when read by catalog-page-heads):
    title, number, English titles, second titles, credits, translators,
    scripture. A line that is none of these is left out — lyrics with it."""
    out = {"title": None, "number": None, "english": [], "alts": [], "by": [], "translated": [], "scripture": []}
    if not lines:
        return out
    has_x = "x" in lines[0]
    title = None
    if number_title:
        for line in lines:
            m = re.match(r"^\s*(\d{1,3})\s*[.,]\s*(.+)$", line["text"])
            if not m and number is not None:
                # 「12가나다 노래」「12 가나다 노래」: the page's own number,
                # printed onto the title with no stop after it.
                m = re.match(r"^\s*(%d)\s*(?=[가-힣])(.+)$" % number, line["text"])
            if m and hangul(m.group(2)) >= 2 and line["y"] < 0.06:
                title, out["number"] = line, int(m.group(1))
                out["title"] = tidy(m.group(2))
                break
    if title is None:
        candidates = [l for l in lines if l["y"] < 0.07 and hangul(l["text"]) >= 2 and not is_chord_line(l["text"])]
        if not candidates:
            return out
        title = max(candidates, key=lambda l: l["h"])
        text = re.sub(r"^\s*\d{1,3}\s*[.,]\s*", "", title["text"])
        if number is not None:
            text = re.sub(r"^\s*%d\s*(?=[가-힣])" % number, "", text)
        out["title"] = tidy(text)
    # The band under the title, down to the first line of chords.
    first_chords = min((l["y"] for l in lines if l["y"] > title["y"] + 0.03 and is_chord_line(l["text"])
                        and len(l["text"]) <= 12), default=title["y"] + 0.17)
    band = [l for l in lines if l is not title and title["y"] - 0.02 <= l["y"] < min(first_chords - 0.004, title["y"] + 0.17)
            and l["h"] < title["h"] * 0.9]
    for line in band:
        text = tidy(line["text"])
        if not text or NOISE.search(text):
            continue
        m = re.match(r"^\(?\s*(?:원제|부제|원곡)\s*[:：]\s*(.+?)\)?$", text)
        if m:
            out["alts"].append(tidy(m.group(1)))
            continue
        if SCRIPTURE.match(text):
            out["scripture"].append(re.sub(r"\s+", " ", text))
            continue
        if PASSAGE_HINT.search(text):
            # 「(Ps 시 100:1)」「A Song of Light (LK 눅 2:10)」: a passage
            # beside other words. Kept for apply_bible, which reads only the
            # passages out of it; the line goes on to be read as before.
            out["scripture"].append(re.sub(r"\s+", " ", text))
        m = re.match(r"^(.+?)\s*(?:공동\s*번역|번역|역)$", text)
        if m and hangul(text):
            out["translated"] += [tidy(re.sub(r"\s+공$", "", t)) for t in re.split(r"\s*(?:&|,)\s*", m.group(1)) if tidy(t)]
            continue
        m = CREDIT.search(text)
        if m:
            who = tidy(text[m.end():])
            if who and not NOISE.search(who):
                out["by"].append(who)
            continue
        if is_chord_line(text):
            continue
        middle = centred(line) if has_x else None
        if latin(text) >= 4 and not hangul(text):
            if middle is True and not name_like(text):
                out["english"].append(text)
            elif middle is None and not name_like(text) and line["y"] < title["y"] + 0.1:
                out["english"].append(text)
            elif name_like(text) and middle is not True:
                out["by"].append(text)
            continue
        if hangul(text) and not latin(text):
            if text == "작자미상":
                out["by"].append(text)
            elif middle is False and name_like(text):
                out["by"].append(text)
            elif middle is True and line["y"] < title["y"] + 0.07 and 4 <= hangul(text) <= 14 and "-" not in text:
                out["alts"].append(text)
    return out


def clean_english(text, known_artists):
    """An English title as it would be searched for: not a hymn number, a
    version note, a team or a chord the OCR took for words."""
    text = re.sub(r"^\s*hymn\s*\d+\s*,?\s*", "", text, flags=re.I)
    text = re.sub(r"\s*\((?:lk|luke|ps|mt|jn|is|isa)\.?\s*[\d:,\s-]+\)\s*$", "", text, flags=re.I)
    text = tidy(text.replace("|", "I"))
    if not text or latin(text) < 3 or norm(text) in known_artists:
        return None
    if re.search(r"\b(?:version|ver)\b|\bby\b", text, re.I) or CHORDISH.match(text) or '"' in text:
        return None
    if all(INSTRUMENT.match(part) for part in re.split(r"[;,/&+]", text)):
        return None
    return text


# A part's name a chart prints in Latin letters: 「A.GUITAR」「Synth」「E.Guitar」.
INSTRUMENT = re.compile(r"(?i)^\s*(?:[AE]\s*\.?\s*)?(?:guitars?|bass|synth(?:esizer)?|piano|drums?|keys|pad|vocals?|choir|"
                        r"strings|organ|lead|inst\.?|mr|ar)\s*$")


def fold_spellings(songs, field):
    """One spelling for one name: the most used of those that read the same
    without spacing, or one letter from a name used five times or more —
    「가나선교딘」 is 「가나선교단」 misread."""
    counts = Counter(n for s in songs for n in s.get(field, []))
    by_norm = defaultdict(Counter)
    for name, n in counts.items():
        by_norm[norm(name)][name] += n
    canonical = {k: c.most_common(1)[0][0] for k, c in by_norm.items()}
    total = {k: sum(c.values()) for k, c in by_norm.items()}
    for k in list(canonical):
        # A rare spelling one letter (two, in a long name) from a far
        # commoner one is that one misread.
        near = [f for f in total if f != k and total[f] >= max(5, total[k] * 5) and len(k) >= 3
                and edit_distance(k, f, 2) <= (2 if len(k) >= 5 else 1)]
        if len(near) == 1:
            canonical[k] = canonical[near[0]]
    for s in songs:
        if field in s:
            folded = []
            for name in s[field]:
                name = canonical.get(norm(name), name)
                if name not in folded:
                    folded.append(name)
            s[field] = folded


ONE_SYLLABLE_WORDS = set("주내나날늘온이그새큰참곧또왜수것맘길말꿈빛손몸삶앞너네왕밤땅")


def respace(songs):
    """A title the lists wrote solid — 「새벽별노래하나」 — spaced with the
    words the spaced titles use, when every piece is one of them; else as
    it was. Only how it is shown: matching ignores spacing."""
    words = Counter()
    for song in songs:
        for t in [song["title"]] + song.get("variants", []):
            if " " in t:
                for w in re.findall(r"[가-힣]+", t):
                    words[w] += 1
    for song in songs:
        title = song["title"]
        if " " in title or not re.fullmatch(r"[가-힣]{5,}", title):
            continue
        n = len(title)
        best = [None] * (n + 1)
        best[0] = (0, 0, [])
        for i in range(n):
            if best[i] is None:
                continue
            for j in range(i + 1, min(n, i + 10) + 1):
                w = title[i:j]
                if w in words and (len(w) > 1 or w in ONE_SYLLABLE_WORDS):
                    c = (best[i][0] + 1, best[i][1] - words[w], best[i][2] + [w])
                    if best[j] is None or c[:2] < best[j][:2]:
                        best[j] = c
        if best[n] and len(best[n][2]) > 1:
            song["title"] = " ".join(best[n][2])


def split_names(by):
    names = []
    for credit in by:
        for name in re.split(r"\s*(?:&|/|,|\band\b|및)\s*", credit):
            name = tidy(CREDIT.sub("", tidy(name).lstrip("•·*")))
            name = re.sub(r"\s+공$", "", name)
            if name and name not in names and name != "작자미상":
                names.append(name)
    return names


# ---------------------------------------------------------------------------
# Build

class Union:
    def __init__(self):
        self.parent = {}
        self.members = {}

    def find(self, a):
        self.parent.setdefault(a, a)
        while self.parent[a] != a:
            self.parent[a] = self.parent[self.parent[a]]
            a = self.parent[a]
        return a

    def join(self, a, b):
        a, b = self.find(a), self.find(b)
        if a != b:
            keep, gone = min(a, b), max(a, b)
            self.parent[gone] = keep
            self.members[keep] = self.members.get(keep, [keep]) + self.members.pop(gone, [gone])

    def group(self, a):
        root = self.find(a)
        return self.members.get(root, [root])


def two_numbers(union, mentions, a, b, books):
    """Joining a's song and b's would give one book two numbers in one
    song — two songs, whatever their titles say."""
    def numbered(i):
        return {(mentions[j]["src"], mentions[j]["number"]) for j in union.group(i)
                if mentions[j]["number"] and mentions[j]["src"] in books}
    left, right = numbered(a), numbered(b)
    return any(src == other_src and no != other_no for src, no in left for other_src, other_no in right)


def edit_distance(a, b, limit=2):
    if abs(len(a) - len(b)) > limit:
        return limit + 1
    previous = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        current = [i]
        for j, cb in enumerate(b, 1):
            current.append(min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (ca != cb)))
        previous = current
    return previous[-1]


def witnessed(left, right):
    """Two titles a letter apart are one song only when something else
    says so: the lists' own song group, an English title or a composer.
    Two numbers in one book are two songs, whatever their titles."""
    numbers = {(m["src"], m["number"]) for m in left if m["number"]}
    if any(m["number"] and (m["src"], m["number"]) not in numbers and m["src"] in {s for s, _ in numbers} for m in right):
        return None
    groups = {m["group"] for m in left if m["group"]}
    if any(m["group"] in groups for m in right if m["group"]):
        return "song group"
    english = {norm(e) for m in left for e in m["english"]}
    if any(norm(e) in english for m in right for e in m["english"]):
        return "English title"
    by = set(split_names([b for m in left for b in m["by"]]))
    if by & set(split_names([b for m in right for b in m["by"]])):
        return "composer"
    return None


def close_titles(mentions, union, books, judged):
    """Songs whose titles are close — one the start of the other, or a
    letter apart — across the songbooks: each book prints a song's title
    its own way (「새벽 별 노래」, 「새벽 별 노래 부르며」),
    and a song in several books is one many congregations sang. But a
    close title is as often another song (「은혜의 강」 and 「은혜의 강가에
    서서」), so two are joined only when something says so: a
    composer, an English title, a song group, or a judgement kept in
    `judged` (Tools/judge-same-songs.py). Two numbers of one book are two
    songs. Returns what was joined and the pairs still to judge."""
    by_key = defaultdict(list)
    for i, m in enumerate(mentions):
        by_key[norm(m["title"])].append(i)
    # 「사랑합니다 (노래책 206)」: a title its own book gives several songs
    # names none of them — no title can be close to it.
    numbered_title = re.compile(r"\(\S+ \d+\)$")
    booked = {k for k, ids in by_key.items() if any(mentions[i]["src"] in books for i in ids)
              and not any(numbered_title.search(mentions[i]["title"]) for i in ids)}
    starts = defaultdict(list)
    for k in booked:
        if len(k) >= 5:
            starts[k[:3]].append(k)
    merges, ask, seen = [], [], set()
    for keys in starts.values():
        keys.sort(key=len)
        for x_index, a in enumerate(keys):
            for b in keys[x_index + 1:]:
                near = len(a) >= 6 and len(b) - len(a) <= 1 and a[:2] == b[:2] and edit_distance(a, b, 1) <= 1
                prefix = b.startswith(a) and len(b) - len(a) <= 8
                if not (near or prefix):
                    continue
                left_root, right_root = union.find(by_key[a][0]), union.find(by_key[b][0])
                if left_root == right_root or (left_root, right_root) in seen:
                    continue
                seen.add((left_root, right_root))
                if two_numbers(union, mentions, by_key[a][0], by_key[b][0], books):
                    continue  # two numbers of one book
                # What each song as joined so far knows, not the title's
                # own mentions alone.
                left = [mentions[i] for i in union.group(by_key[a][0])]
                right = [mentions[i] for i in union.group(by_key[b][0])]
                said = f"{mentions[by_key[a][0]]['title']} = {mentions[by_key[b][0]]['title']}"
                witness = witnessed(left, right)
                verdict = judged.get(tuple(sorted((a, b))))
                if witness or verdict == "same":
                    union.join(by_key[a][0], by_key[b][0])
                    merges.append(f"close title ({witness or 'judged'}): {said}")
                elif verdict is None:
                    def side(ms):
                        return {"title": ms[0]["title"],
                                "other titles": sorted({t for m in ms for t in m["alts"]})[:4],
                                "books": sorted({f"{m['src']} {m['number']}" if m["number"] else m["src"] for m in ms})[:6],
                                "writers": sorted({w for m in ms for w in m["by"]})[:3],
                                "english": sorted({e for m in ms for e in m["english"]})[:2],
                                "keys": sorted({k for m in ms for k in m["keys"]})[:3]}
                    ask.append({"pair": [a, b], "a": side([mentions[i] for i in by_key[a]] + left),
                                "b": side([mentions[i] for i in by_key[b]] + right)})
    return merges, ask


def close_songs(mentions, clusters, judged):
    """Close titles across everything, once the hymnal, album tracks and
    classics are in: close_titles sees only the songbooks, so a hymn whose
    songbook entry prints its first words (「새벽 별」, 「새벽 별 노래하네」)
    or a team's album track under a shortened title stayed a song of its
    own (2026-11-28). The same rules: one title starts the other, joined
    on evidence (an English title, a composer, a song group) or a kept
    judgement, never into two numbers of one book or two hymns. Joins
    `clusters` in place; returns what was joined and the pairs to judge."""
    def numbers(ids):
        out = set()
        for i in ids:
            m = mentions[i]
            if m.get("number"):
                out.add((m["src"], str(m["number"])))
            for src, no in m.get("places") or []:
                out.add((src, str(no)))
        return out
    def hymns(ids):
        return {mentions[i]["hymn"] for i in ids if mentions[i].get("reference") and mentions[i].get("hymn")}
    def apart(a_ids, b_ids):
        left, right = numbers(a_ids), numbers(b_ids)
        if any(s == t and n != m for s, n in left for t, m in right):
            return True
        x, y = hymns(a_ids), hymns(b_ids)
        return bool(x and y and not x & y)
    # A medley — a post of two songs, a video 「가 & 나」 — lends each of
    # its songs the other's group and English title: no evidence, and no
    # title to be close to.
    medley_title = re.compile(r"[&+/]| , |\bmedley\b|메들리", re.I)
    numbered_title = re.compile(r"\(\S+ \d+\)$")
    def single(i):
        m = mentions[i]
        return not m.get("medley") and not medley_title.search(m["title"])
    def witness(a_ids, b_ids):
        left = [mentions[i] for i in a_ids if single(i)]
        right = [mentions[i] for i in b_ids if single(i)]
        groups = {m["group"] for m in left if m.get("group")}
        if any(m.get("group") in groups for m in right if m.get("group")):
            return "song group"
        # Two different words at least: 「Hallelujah!」 and 「Holy, Holy,
        # Holy」 name a dozen songs.
        def telling(e):
            return len(norm(e)) >= 6 and len(set(re.findall(r"[a-z]+", e.lower()))) >= 2
        x = {norm(e) for m in left for e in m["english"] if telling(e)}
        y = {norm(e) for m in right for e in m["english"] if telling(e)}
        if x & y or any(len(min(e, f, key=len)) >= 10 and (e.startswith(f) or f.startswith(e)) for e in x for f in y):
            return "English title"
        if set(split_names([b for m in left for b in m["by"]])) & set(split_names([b for m in right for b in m["by"]])):
            return "composer"
        return None

    root_of = {root: root for root in clusters}
    def find(r):
        while root_of[r] != r:
            root_of[r] = root_of[root_of[r]]
            r = root_of[r]
        return r
    keys_of = defaultdict(set)
    for root, ids in clusters.items():
        for i in ids:
            if not single(i):
                continue
            for t in [mentions[i]["title"]] + mentions[i]["alts"]:
                k = norm(t)
                # 「사랑합니다 (노래책 206)」 names none of a book's songs of
                # that title (close_titles).
                if len(k) >= 5 and hangul(t) and not medley_title.search(t) and not numbered_title.search(t):
                    keys_of[k].add(root)
    starts = defaultdict(list)
    for k in keys_of:
        starts[k[:3]].append(k)
    merges, ask, seen = [], [], set()
    for keys in starts.values():
        keys.sort(key=len)
        for x_index, a in enumerate(keys):
            for b in keys[x_index + 1:]:
                if not (b.startswith(a) and len(b) - len(a) <= 8):
                    continue
                for ra in sorted(keys_of[a]):
                    for rb in sorted(keys_of[b]):
                        left_root, right_root = find(ra), find(rb)
                        if left_root == right_root:
                            continue
                        pair = tuple(sorted((a, b)))
                        if (pair, left_root, right_root) in seen:
                            continue
                        seen.add((pair, left_root, right_root))
                        a_ids, b_ids = clusters[left_root], clusters[right_root]
                        if apart(a_ids, b_ids):
                            continue
                        left = [mentions[i] for i in a_ids if single(i)] or [mentions[i] for i in a_ids]
                        right = [mentions[i] for i in b_ids if single(i)] or [mentions[i] for i in b_ids]
                        said_by = witness(a_ids, b_ids)
                        # A judgement is kept by the two titles: it speaks
                        # for two songs only when each title is one song's.
                        alone = len(keys_of[a]) == 1 and len(keys_of[b]) == 1
                        verdict = judged.get(pair) if alone else "different"
                        def named(ms, key):
                            return next((t for m in ms for t in [m["title"]] + m["alts"] if norm(t) == key), ms[0]["title"])
                        said = f"{named(left, a)} = {named(right, b)} (songs {left[0]['title']} / {right[0]['title']})"
                        if said_by or verdict == "same":
                            keep, gone = min(left_root, right_root), max(left_root, right_root)
                            clusters[keep] = clusters[keep] + clusters.pop(gone)
                            root_of[gone] = keep
                            merges.append(f"close song ({said_by or 'judged'}): {said}")
                        elif verdict is None:
                            def side(ms, key):
                                title = named(ms, key)
                                return {"title": title,
                                        "other titles": sorted({t for m in ms for t in [m["title"]] + m["alts"]
                                                                if t != title})[:4],
                                        "books": sorted({f"{m['src']} {m['number']}" if m.get("number") else m["src"]
                                                         for m in ms if not m.get("reference")}
                                                        | {f"hymnal {m['hymn']}" for m in ms if m.get("reference") and m.get("hymn")})[:6],
                                        "writers": sorted({w for m in ms for w in m["by"]})[:3],
                                        "english": sorted({e for m in ms for e in m["english"]})[:2],
                                        "teams": sorted({t for m in ms for t in m.get("artists", [])})[:3],
                                        "keys": sorted({k for m in ms for k in m.get("keys", [])})[:3]}
                            ask.append({"pair": list(pair), "a": side(left, a), "b": side(right, b)})
    return merges, ask


def load_same_judged(path):
    """(title key, title key) → 「same」, 「different」 or 「unsure」."""
    out = {}
    if path and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            for line in f:
                if line.strip():
                    r = json.loads(line)
                    out[tuple(sorted(r["pair"]))] = r["verdict"]
    return out


def load_heads(path):
    heads = {}
    if path and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    record = json.loads(line)
                except ValueError:
                    continue
                heads[record["name"]] = record["lines"] if "x" in (record["lines"] or [{}])[0] or not record["lines"] \
                    else sorted(record["lines"], key=lambda l: l["y"])
    return heads


def load_drafts(config):
    drafts = {}
    for rel in config["drafts"]:
        for path in glob.glob(os.path.join(at(config, rel), "*.json")):
            with open(path, encoding="utf-8") as f:
                try:
                    record = json.load(f)
                except ValueError:
                    continue
            drafts[record["name"]] = record
    return drafts


def draft_key(records):
    """A page set's key: what a draft's note says, else what its chords say
    — the opening's, since a song that steps up starts in the first."""
    for record in records:
        m = re.search(r"(?:[Kk]ey of|in)\s+([A-G][b#♭♯]?)\s*(major|minor)?", record.get("page_note") or "")
        if m:
            key = parse_key(m.group(1).replace("♭", "b").replace("♯", "#") + ("m" if m.group(2) == "minor" else ""))
            if key:
                return key, "note"
    chords = [c["text"] for record in records for c in record.get("chords", [])]
    if len(chords) < 4:
        return None, None
    opening = chords[:max(12, len(chords) * 6 // 10)]
    return key_of(opening), "chords"


VIDEO_PIECE = re.compile(r"\s*[|│ㅣ]\s*")
NOT_A_TITLE = re.compile(r"(?i)\bver\b|ver\.|live|official|conference|컨퍼런스|worship|feat|acoustic|session|cover|"
                         r"m/v|\bmv\b|lyric|가사|full|mr\b|inst|\d{4}|\bsub\b|자막|video|audio|teaser|clip|\bkey\b|chord|_|\[|"
                         # What a channel calls a kind of video, and a name cut short.
                         r"version|how to play|song story|\bguest\b|\bcam\b|re-?edit|\bby$|^with$|\]")
# A video's title that is no song's: a rehearsal, a vlog, an announcement.
NOT_A_SONG = re.compile(r"리허설|장면|브이로그|vlog|인터뷰|비하인드|예고|티저|공지|하이라이트|메이킹|오픈|소개|스케치|첼로|"
                        r"(?i:cello|piano solo)|"
                        r"\.\.|\?|#|(?i:rehearsal|behind|interview|teaser|trailer|highlight|intro$|outro$)")


def album_mentions(record, channel, known_artists):
    """A playlist's videos as mentions of songs: a video of a song's
    length whose title the app reads a song from (PlanSongTitle, at
    collection). Its English title is a piece beside the song that the
    playlist's other videos do not share — those are the album's name."""
    items = record.get("items", [])
    shared = Counter()
    for item in items:
        for piece in set(norm(p) for p in VIDEO_PIECE.split(item["title"])[1:]):
            shared[piece] += 1
    boiler = {p for p, n in shared.items() if n >= max(2, 0.4 * len(items))}
    boiler |= {norm(p) for p in VIDEO_PIECE.split(record["title"])} | {norm(record["channel"])}
    year = re.search(r"(?<!\d)(?:19|20)\d{2}(?!\d)", record["title"])
    out = []
    for item in items:
        song, seconds = item.get("song"), item.get("seconds")
        if not song or seconds is None:
            continue
        parts = [tidy(p) for p in re.split(r"\s*\+\s*", song) if tidy(p)]
        if seconds < 60 or seconds > (1500 if len(parts) > 1 else 900):
            continue   # a teaser, a Short, or a whole set
        english = []
        if len(parts) == 1:
            for piece in VIDEO_PIECE.split(item["title"])[1:]:
                bare = tidy(re.sub(r"\([^)]*\)|\[[^\]]*\]", "", piece))
                if norm(piece) in boiler or norm(bare) in boiler or not bare:
                    continue
                if latin(bare) >= 3 and not hangul(bare) and not NOT_A_TITLE.search(bare) \
                        and not INSTRUMENT.match(bare) and norm(bare) not in known_artists:
                    english.append(bare)
                break   # only the piece right after the song
        published = item.get("published") or record.get("published") or ""
        for part in parts:
            # 「가나 노래 - 가나팀」: a team after a dash is not the song.
            m = re.match(r"^(.*\S)\s+-\s+(\S.{0,24})$", part)
            if m and (norm(m.group(2)) in known_artists or latin(m.group(2)) and not hangul(m.group(2))):
                part = m.group(1)
            # 「가나다 노래_찬송가」「라마바 노래-홍길동」: what follows
            # an underscore, or a name after a dash, is not the song.
            if "_" in part:
                part = tidy(part.split("_")[0])
            m = re.match(r"^(.*[가-힣])\s*-\s*([가-힣]{2,4})$", part)
            if m and name_like(m.group(2)):
                part = m.group(1)
            part = part.strip(" '\"‘’“”")
            # 「가나다 (축복송」: a parenthesis the title's length cut off.
            part = tidy(re.sub(r"\s*\([^)]*$", "", part))
            if not part or NOT_A_SONG.search(part) or len(part) > 30 or norm(part) == norm(channel["name"]):
                continue
            alts, artists = [], [channel["name"]]
            at_ = item["title"].find(part)
            if at_ >= 0:
                m = re.match(r"\s*\(([^)]*)\)", item["title"][at_ + len(part):])
                if m:
                    kind, value = artist_or_title(m.group(1), known_artists)
                    if kind == "alt":
                        alts.append(value)
                    elif kind == "english" and len(parts) == 1 and not NOT_A_TITLE.search(value):
                        english.append(value)
            title, beside = split_scripts(part)
            if beside and NOT_A_TITLE.search(beside):
                beside = None
            out.append({"src": channel["id"], "post": None, "group": None, "title": title, "alts": alts,
                        "artists": artists, "hymn": item.get("hymn"), "keys": [], "orig": [],
                        "english": english + ([beside] if beside else []), "by": [], "translated": [],
                        "scripture": [], "medley": len(parts) > 1, "draft_key": None, "signature": None,
                        "number": None, "video": item["videoId"], "playlist": record["playlistId"],
                        "collection": record.get("kind") != "album",
                        "album": record["title"] if record.get("kind") == "album" else None,
                        "year": int(year.group(0)) if year else (int(published[:4]) if published[:4].isdigit() else None),
                        "track": item.get("pos")})
    return out


def drop_channel_words(mentions, review):
    """An English piece of a channel's titles that stands beside three
    songs is the channel's word for a kind of video — 「가나다 노래 | HOW
    TO PLAY | 메인건반」, 「… | E.Guitar」, 「… | Song Story」 — and no
    song's English name.

    A playlist's shared pieces are left out where they are read
    (album_mentions), but only within the playlist, and an upload is a
    playlist of one. So such a word became the English name of each song
    it stood beside — and a wrong name is not only shown: a publisher's
    translation of that title, under its true English name, was 「kept
    apart, another original」 and stood as a second song of the same
    title. One had the team's albums, the other the videos (user,
    2026-11-30: a team's single whose song's page had one video, another
    team's notice)."""
    beside = defaultdict(set)
    for m in mentions:
        if m.get("video"):
            for e in m["english"]:
                beside[(m["src"], norm(e))].add(norm(m["title"]))
    words = {key: len(titles) for key, titles in beside.items() if len(titles) >= 3}
    for m in mentions:
        if m.get("video") and m["english"]:
            m["english"] = [e for e in m["english"] if (m["src"], norm(e)) not in words]
    for (src, word), count in sorted(words.items()):
        review.append(f"a channel's word, not a song's English name: {src} {word} (beside {count} songs)")
    return words


# ---------------------------------------------------------------------------
# Releases: a worship team's own albums (catalog/discography.jsonl, from the
# iTunes Lookup API and the teams' own album pages) and the classics' first
# releases (catalog/classics.jsonl, MusicBrainz). Where a song comes from —
# a songbook only gathered it later (user, 2026-11-23: 「찬양집도 원본 출처
# 그 자체는 아니야」).

TRACK_NOISE = re.compile(r"\s*[\(\[](?:[^)\]]*\b(?:live|ver\.?|version|feat\.?|featuring|with|acoustic|remaster(?:ed)?|"
                         r"radio|edit|reprise|demo|session|bonus|original|korean|kor|eng|english)\b[^)\]]*|"
                         r"[^)\]]*(?:버전|라이브|실황|편곡|어쿠스틱|리마스터)[^)\]]*)[\)\]]", re.I)
# The same said without brackets, after a dash and in quotes — 「"가나다
# Abc - Acoustic"」: a version of the song, not a song of that name (user,
# 2026-11-29: two such tracks stood as songs beside the songs they are).
TRACK_TAIL = re.compile(r"\s[-–—]\s*(?:live|ver\.?|version|acoustic|remaster(?:ed)?|radio edit|reprise|demo|"
                        r"버전|라이브|실황|어쿠스틱|리마스터)\s*$", re.I)
TRACK_MR = re.compile(r"(?i)\b(?:mr|inst\.?|instrumental|accompaniment|karaoke|반주|연주곡?)\b|\(mr\)|반주|연주곡")
COMPILATION = re.compile(r"(?i)\bbest\b|베스트|모음|collection|컬렉션|anthology|essential|greatest|hits\b|선곡|"
                         r"repackage|리패키지|remaster|anniversary|주년|클래식|\bclassics?\b|재발매|reissue")
# An album of others' songs — hymns, a team singing older songs — is a
# later recording, never where a song came from.
COVERS = re.compile(r"(?i)찬송가|\bhymns?\b|리메이크|remake|tribute|트리뷰트|다시 부르는")


def release_parts(title):
    """An album track's song or songs: its title without 「(Live)」
    「(feat. 누구)」, 「A + B」 a medley; nothing for an MR or a 연주곡."""
    if TRACK_MR.search(title):
        return []
    bare = tidy(TRACK_NOISE.sub("", title))
    bare = tidy(TRACK_TAIL.sub("", bare.strip('"“”')))
    parts = [tidy(p) for p in re.split(r"\s+[+/&]\s+|\s*\+\s*", bare) if tidy(p)]
    return parts if all(not NOT_A_SONG.search(p) for p in parts) else []


def release_mentions(record, source_id, artist):
    """An album's tracks as mentions of songs, each carrying the release."""
    year = None
    for date in (record.get("officialDate"), record.get("released")):
        if date and str(date)[:4].isdigit():
            year = int(str(date)[:4])
            break
    kind = record.get("kind") or "album"
    compilation = kind == "compilation" or bool(COMPILATION.search(record.get("album", "")))
    if not compilation and (record.get("covers") or COVERS.search(record.get("album", ""))):
        kind = "covers"
    out = []
    for track in record.get("tracks", []):
        if track.get("mr"):
            continue
        # A Korean team's track under an English title is mostly the store's
        # translation of a Korean one (「새벽의 노래」 as 「Song of the
        # Dawn」): it makes no song of its own — it only joins a
        # song already known by that English title (`weak`).
        name = track.get("title", "")
        # Korean in what is left of the title, not in 「(feat. 홍길동)」: a
        # store's track named only by its singer (2026-12-01) is no title.
        parts = release_parts(name)
        weak = not any(hangul(p) for p in parts)
        if weak and any(hangul(p) for p in release_parts(track.get("titleAlt") or "")):
            name, weak = track["titleAlt"], False
            parts = release_parts(name)
        for part in parts:
            title, beside = split_scripts(part)
            m = re.match(r"^(.*?[가-힣].*?)\s*\(([A-Za-z][^)]*)\)$", title)
            if m and latin(m.group(2)) >= 3:
                title, beside = tidy(m.group(1)), tidy(m.group(2))
            if hangul(title) + latin(title) < 2 or len(title) > 40:
                continue
            release = {"src": source_id, "album": record.get("album", ""), "no": track.get("no"),
                       "kind": "compilation" if compilation else kind}
            if year: release["year"] = year
            # The day, to tell the first of two releases of one year: a
            # single in April is where a song came from, not its acoustic
            # session in June. Not written out (release_facts).
            day = next((str(d)[:10] for d in (record.get("officialDate"), record.get("released")) if d), None)
            if day: release["_day"] = day
            if record.get("url"): release["url"] = record["url"]
            out.append({"src": source_id, "post": None, "group": None, "title": title, "alts": [],
                        "artists": [artist], "hymn": None, "keys": [], "orig": [],
                        "english": [beside] if beside and not NOT_A_TITLE.search(beside) else [],
                        "by": [], "translated": [], "scripture": [], "medley": len(parts) > 1,
                        "draft_key": None, "signature": None, "number": None,
                        "release": release, "collection": compilation,
                        "medley_key": f"{record.get('collectionId') or record.get('album')}#{track.get('disc', 1)}-{track.get('no')}",
                        **({"weak": True, "english": [title]} if weak else {})})
    return out


def load_releases(config, review, known_artists):
    """Mentions from the teams' discographies and the classics, and the
    sources they are filed under."""
    mentions, sources = [], []
    spec = config.get("discography")
    if spec and os.path.exists(at(config, spec["file"])):
        ministries = {}
        if spec.get("ministries") and os.path.exists(at(config, spec["ministries"])):
            with open(at(config, spec["ministries"]), encoding="utf-8") as f:
                data = json.load(f)
            for m in (data if isinstance(data, list) else data.get("ministries", [])):
                ministries[m["id"]] = m
        with open(at(config, spec["file"]), encoding="utf-8") as f:
            records = [json.loads(line) for line in f if line.strip()]
        # A team's id is the one written beside it (ministries.json "src"):
        # by position, a team taken out or added renumbered every team after
        # it, and with them the keys their songs' ids rest on (2026-12-01).
        # One without is given the next number no team has had.
        prefix = spec.get("prefix", "d")
        pinned = {k: m["src"] for k, m in ministries.items() if m.get("src")}
        used = [int(v[len(prefix):]) for v in pinned.values() if v[len(prefix):].isdigit()]
        next_no = max(used, default=0) + 1
        ids = {}
        for record in records:
            key = record.get("ministry") or record.get("artist")
            if ministries.get(key, {}).get("dropped"):
                continue
            if key not in ids:
                if key in pinned:
                    ids[key] = pinned[key]
                else:
                    ids[key] = f"{prefix}{next_no}"
                    next_no += 1
                seed = ministries.get(key, {})
                name = seed.get("name") or record.get("artist") or key
                sources.append({"id": ids[key], "kind": "discography", "name": name, "short": name,
                                **({"from": [seed["official"]]} if seed.get("official") else {})})
                known_artists.add(norm(name))
            name = next(s["name"] for s in sources if s["id"] == ids[key])
            made = release_mentions(record, ids[key], name)
            # The team's other names — a channel is often under one of
            # them (attach_weak_releases asks who sings a song).
            for m in made:
                m["team"] = [name] + list(ministries.get(key, {}).get("aliases") or [])
            mentions += made
        for source in sources:
            albums = [r for r in records if ids.get(r.get("ministry") or r.get("artist")) == source["id"]]
            source["note"] = f"앨범 {len(albums)}장"
    spec = config.get("canon")
    if spec and os.path.exists(at(config, spec["songs"])):
        sid = spec.get("id", "cl")
        sources.append({"id": sid, "kind": "canon", "name": spec.get("name", "classics"),
                        "short": spec.get("short", spec.get("name", "classics")),
                        **({"from": spec["from"]} if spec.get("from") else {}),
                        **({"note": spec["note"]} if spec.get("note") else {})})
        with open(at(config, spec["songs"]), encoding="utf-8") as f:
            for line in f:
                if not line.strip():
                    continue
                r = json.loads(line)
                title = tidy(r.get("title", ""))
                if latin(title) + hangul(title) < 2:
                    continue
                # The list's own test (first recorded by 2005, on a CCLI
                # Top 100 or on two albums), narrowed: one artist's studio
                # and live albums are not two congregations.
                if not r.get("canon") or not (r.get("inTop") or r.get("releaseArtists", 0) >= spec.get("artists", 1)):
                    continue
                release = None
                if r.get("firstRelease"):
                    artist, _, album = r["firstRelease"].partition(" — ")
                    release = {"src": sid, "album": album or artist, "artist": artist, "kind": "album"}
                    if r.get("firstYear"): release["year"] = r["firstYear"]
                mentions.append({"src": sid, "post": None, "group": None, "title": title, "alts": [],
                                 "artists": [], "hymn": None, "keys": [], "orig": [], "english": [title],
                                 "by": r.get("writers", []), "translated": [], "scripture": [], "medley": False,
                                 "draft_key": None, "signature": None, "number": None,
                                 "release": release, "ccli": r.get("ccli"), "canon": True})
    if mentions:
        review.append(f"releases: {len(mentions)} mentions from {len(sources)} sources")
    return mentions, sources


def surnames(names):
    return {n.split()[-1].lower() for n in names if latin(n) >= 3 and not hangul(n) and n.split()}


def attach_canon(canon, mentions, clusters, review, merges):
    """A classic joins the one song already known by its English title —
    a Korean song, its translation — unless both name writers and none
    agree (another song of that name); with none, or two, it is a song
    of its own."""
    by_english = defaultdict(set)
    for root, ids in clusters.items():
        group = [mentions[i] for i in ids]
        for m in group:
            for e in m["english"] + ([m["title"]] if latin(m["title"]) >= 3 and not hangul(m["title"]) else []):
                if len(norm(e)) >= 4:
                    by_english[norm(e)].add(root)
    joined = alone = apart = 0
    for m in canon:
        roots = by_english.get(norm(m["title"]), set())
        if len(roots) == 1:
            root = next(iter(roots))
            theirs = surnames(b for i in clusters[root] for b in mentions[i]["by"])
            ours = surnames(m["by"])
            if theirs and ours and not theirs & ours:
                apart += 1
                merges.append(f"classic kept apart, other writers: {m['title']}")
                roots = set()
        mentions.append(m)
        if len(roots) == 1:
            clusters[next(iter(roots))].append(len(mentions) - 1)
            joined += 1
        else:
            clusters[len(mentions) - 1] = [len(mentions) - 1]
            alone += 1
    review.append(f"classics: {joined} joined the song known by that English title, "
                  f"{alone} songs of their own ({apart} kept apart by their writers)")


def attach_weak_releases(weak, mentions, clusters, review):
    """English-titled tracks of Korean teams: each joins the one song that
    already goes by that English title — the same team's first, if two
    do — and is dropped otherwise, never a song of its own.

    And not on the word of another team's video alone. Two songs go by
    one English name far more often than by one Korean: a store's two words
    — 「Abc Only」, a 「Light」, a 「Prayer」 — are whatever the team
    called its own song in English, and a track of 2005 was joined to another team's song of
    2016 because that team's video had put the same two words beside its
    title (2026-11-30). A name only videos give a song joins a track when

      • the song is a translated one — a hymn, or one foreign writers
        wrote: the name beside it is the name it came by, and a team's
        track under it is that song; or
      • the team is known for the song — its channel has it, a chart or
        its writers name the team, an album of its own lists it in Korean.

    A name printed for the song — on a chart, in a songbook's index, by
    the hymnal or a publisher — joins as before. A track left out here
    is left for the team's own videos to say (attach_tracks_by_videos)."""
    by_english = defaultdict(set)
    proven = defaultdict(set)
    teams = {}
    for root, ids in clusters.items():
        group = [mentions[i] for i in ids]
        translated = any(m["hymn"] for m in group) or \
            any(latin(b) >= 3 and not hangul(b) for m in group for b in m["by"])
        for m in group:
            for e in m["english"] + ([m["title"]] if latin(m["title"]) >= 3 and not hangul(m["title"]) else []):
                if len(norm(e)) >= 4:
                    by_english[norm(e)].add(root)
                    if translated or not m.get("video"):
                        proven[norm(e)].add(root)
        teams[root] = {norm(a) for m in group for a in m["artists"] + m["by"]}

    def sings(m, root):
        return any(same_team_name(name, artist) for name in m.get("team") or m["artists"][:1] for artist in teams[root])

    joined, left, unproven = 0, [], 0
    for m in weak:
        key = norm(m["title"])
        roots = by_english.get(key, set())
        if len(roots) > 1:
            same_team = {r for r in roots if sings(m, r)}
            roots = same_team if len(same_team) == 1 else set()
        if len(roots) == 1:
            root = next(iter(roots))
            if root not in proven[key] and not sings(m, root):
                unproven += 1
                review.append(f"english-titled track, only another team's video names the song so: {m['artists'][0]} "
                              f"{m['title']} ({m['release'].get('album', '')}) — {mentions[clusters[root][0]]['title']}")
                roots = set()
        if len(roots) != 1:
            left.append(m)
            continue
        mentions.append(m)
        clusters[next(iter(roots))].append(len(mentions) - 1)
        joined += 1
    review.append(f"english-titled tracks: {joined} joined a song known by that title, {len(left)} left out "
                  f"({unproven} that only another team's video named so)")
    return left


# One song under two names, a Korean and an English (user, 2026-11-29:
# 「같은 노래인데 제목을 영어와 한국으로 표시할 수 있어 … 같은 노래면
# 하나로」). A team's album in the store lists 「Abc Def」; the same team's
# channel posts 「가나다 노래 Abc Def」. The video's title is the team
# itself saying the two are one song — the only evidence there is: nothing
# here translates a title, and a guessed join is silent and wrong.

LATIN_RUN = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ,.'’&!?-]*")
RUN_TAIL = re.compile(r"(?i)(?:(?:^|\s+)(?:official|video|m/?v|lyrics?|live|cover|clip|audio|ver\.?|version|4k|hd|full))+\s*$")


def latin_runs(title):
    """The English names in a video's title, each as it stands between the
    Korean and the marks around it: 「가나다 노래 Abc Def | Some Camp 2024
    (Official Video)」 → 「Abc Def」, 「Some Camp 2024」, 「Official Video」."""
    out = []
    for piece in re.split(r"[|ㅣ│/()\[\]【】「」『』<>:;~·+]|\s[-–—]\s", title):
        for run in LATIN_RUN.findall(piece):
            run = tidy(RUN_TAIL.sub("", tidy(run)))
            if latin(run) >= 3:
                out.append(run)
    return out


def names_one_song(title):
    """Whether a video's title is one song's: no 「+」 or 「 & 」 between
    two, and a 「/」 only between its Korean title and its English —
    「가나다 노래 / Abc Def - 팀」 — not between two songs (「가나 / 다라
    Abc / Def」, 「01 Abc / 02 가나다」)."""
    if re.search(r"\+|\s&\s", title):
        return False
    # What stands in brackets or after the song — 「(한국어 번안)」,
    # 「| 팀」, 「- 팀」 — is not a second song.
    head = re.split(r"\s[|ㅣ│]\s", title)[0]
    head = re.sub(r"\s[-–—]\s[^/]*$", "", re.sub(r"[\(\[][^)\]]*[\)\]]", " ", head))
    pieces = [p for p in head.split("/") if p.strip()]
    numbered = sum(1 for p in pieces if re.match(r"\s*\d{1,2}[_.)]?\s", p))
    return sum(1 for p in pieces if hangul(p)) < 2 and numbered < 2


def same_team_name(a, b):
    """A channel's name and a team's: the same, or one holding the other —
    「WECCLESIA 위클레시아」, 「위클레시아」 — as the app pairs them
    (TeamAlbums.sameName)."""
    x, y = norm(a), norm(b)
    return min(len(x), len(y)) >= 3 and (x == y or x in y or y in x)


def attach_tracks_by_videos(left, mentions, clusters, section, sources, review):
    """English-titled tracks no song was known by: each joins the one song
    its own team's channel names beside that title, and is left out
    otherwise. `section`: the channels' videos as last read to songs
    (catalog/videos.json) — a song there is found here by its title."""
    if not section or not left:
        return left
    by_title = defaultdict(set)
    for root, ids in clusters.items():
        for i in ids:
            for t in [mentions[i]["title"]] + mentions[i]["alts"]:
                if hangul(t) >= 2:
                    by_title[norm(t)].add(root)
    rows = section["videos"]
    # A video of two songs — 「가나다 노래 + Abc Def」, a medley — says of
    # neither that it is the other: 「Abc Def」 there is the second song.
    # Only a video of one song, with that song's Korean title in its own,
    # puts an English name beside it.
    songs_of = Counter(place for row in section["songs"] for place in row[5])
    sung = defaultdict(lambda: defaultdict(list))        # channel → song → its videos' titles
    for row in section["songs"]:
        roots = by_title.get(norm(row[1]), set())
        if len(roots) != 1:
            continue
        for place in row[5]:
            if not 0 <= place < len(rows):
                continue
            title = rows[place][1]
            alone = songs_of[place] == 1 and names_one_song(title) and norm(row[1]) in norm(title)
            # The channel has the song either way; the title speaks only alone.
            sung[rows[place][2]][next(iter(roots))].append(title if alone else "")
    # Whose channel each is: a team's by name, else by the songs they share.
    released = defaultdict(set)
    for root, ids in clusters.items():
        for i in ids:
            if mentions[i].get("release") and not mentions[i].get("canon"):
                released[mentions[i]["src"]].add(root)
    names = {s["id"]: s["name"] for s in sources if s.get("kind") == "discography"}
    channel_of, taken = {}, set()
    for at_, channel in enumerate(section["channels"]):
        named = [src for src, name in names.items() if src not in channel_of and same_team_name(name, channel[1])]
        if len(named) == 1:
            channel_of[named[0]] = at_
            taken.add(at_)
    shared = []
    for at_, songs in sung.items():
        if at_ in taken:
            continue
        counts = sorted(((len(set(songs) & released[src]), src) for src in names if src not in channel_of), reverse=True)
        if counts and counts[0][0] >= 5 and (len(counts) < 2 or counts[0][0] >= 2 * counts[1][0]):
            shared.append((counts[0][0], at_, counts[0][1]))
    for _, at_, src in sorted(shared, reverse=True):
        if src not in channel_of and at_ not in taken:
            channel_of[src] = at_
            taken.add(at_)
    beside = {}                                          # channel → an English name → the songs it stands beside
    for at_, songs in sung.items():
        index = defaultdict(set)
        for root, titles in songs.items():
            for title in titles:
                for run in latin_runs(title):
                    index[norm(run)].add(root)
        beside[at_] = index
    joined, still = 0, []
    for m in left:
        at_ = channel_of.get(m["src"])
        key = norm(m["title"])
        roots = beside.get(at_, {}).get(key, set()) if at_ is not None and len(key) >= 4 else set()
        if len(roots) != 1:
            still.append(m)
            continue
        mentions.append(m)
        clusters[next(iter(roots))].append(len(mentions) - 1)
        joined += 1
    review.append(f"english-titled tracks, by the team's own videos: {joined} joined the song the video names beside "
                  f"that title, {len(still)} left out ({len(channel_of)} of {len(names)} teams have a channel read)")
    return still


def release_facts(group):
    """A song's releases, oldest first, and where it first appeared: the
    earliest that is not a compilation."""
    releases, seen = [], set()
    for m in group:
        r = m.get("release")
        if not r:
            continue
        key = (r["src"], norm(r.get("album", "")))
        if key in seen:
            continue
        seen.add(key)
        releases.append({k: v for k, v in r.items() if k != "artist"} | ({"artist": r["artist"]} if r.get("artist") else {}))
    # By the year, and within it by the day where the source gives one —
    # the year alone first: a classic's first release has no day.
    releases.sort(key=lambda r: (r.get("year") or 9999, r.get("_day") or "", r["src"]))
    # A classic came from its own recording: a Korean team's album of its
    # translation is a later one, whatever date the store gives it.
    canon = {m["src"] for m in group if m.get("canon")}
    pool = [r for r in releases if r["src"] in canon] or releases
    first = next((r for r in pool if r.get("year") and r.get("kind") not in ("compilation", "covers")), None)
    origin = None
    if first:
        origin = {"year": first["year"], "album": first.get("album")}
        artist = first.get("artist")
        if artist: origin["artist"] = artist
    return [{k: v for k, v in r.items() if k != "_day"} for r in releases], origin


# ---------------------------------------------------------------------------
# References: the hymnal and a chart publisher's set of translated songs
# (Tools/collect-song-facts.py). Facts about songs rather than charts of
# them: each joins the one song its title names, where nothing it knows
# says otherwise, or stands as a song of its own.

def top_level_parts(text):
    """「가나 (다라) (Abc (Def))」 → 「가나」, [「다라」, 「Abc (Def)」]."""
    outside, inside, depth, current = [], [], 0, ""
    for c in text:
        if c == "(":
            if depth == 0:
                outside.append(current)
                current = ""
            else:
                current += c
            depth += 1
        elif c == ")" and depth > 0:
            depth -= 1
            if depth == 0:
                inside.append(current)
                current = ""
            else:
                current += c
        else:
            current += c
    outside.append(current) if depth == 0 else inside.append(current)
    return tidy(" ".join(outside)), [tidy(p) for p in inside if tidy(p)]


def reference_mention(src, title, **fields):
    mention = {"src": src, "post": None, "group": None, "title": title, "alts": [], "artists": [],
               "hymn": None, "keys": [], "orig": [], "english": [], "by": [], "translated": [],
               "scripture": [], "medley": False, "draft_key": None, "signature": None, "number": None,
               "reference": True, "ccli": None, "themes": [], "time": None, "refs": [], "places": [],
               "credit": None}
    mention.update(fields)
    return mention


def translation_names(titles):
    """A translated song's names from its publisher's titles, the plain
    chart's first: 「가나 (다라) (Abc (Def))」 → 「가나」, [「Abc (Def)」],
    [「다라」] — the Korean title, the English in brackets, second Korean
    titles."""
    korean, english, alts = None, [], []
    for title in titles:
        title = re.sub(r"\s*\(\s*simplified\s*\)\s*", " ", title, flags=re.I).strip()
        # 「가나다 노래_편곡관리」: the publisher's own filing note, left
        # on the title of one song (2026-11-29). Not a word of it.
        title = re.sub(r"_[^\s_()]+$", "", title)
        # 「가나 (다라) Abc (Def))」: the bracket before the English title
        # left out, the one after it kept. Put back, or the English reads
        # as more of the Korean title — 「가나 Abc )」.
        if title.count(")") == title.count("(") + 1:
            tail = re.search(r"\s(?=[A-Za-z][^가-힣]*$)", title)
            if tail:
                title = title[:tail.start()] + " (" + title[tail.end():]
        outside, inside = top_level_parts(title)
        if hangul(outside) and korean is None:
            korean = outside
        elif hangul(outside) and norm(outside) != norm(korean) and outside not in alts:
            alts.append(outside)
        for piece in inside:
            if hangul(piece):
                if norm(piece) != norm(korean or "") and piece not in alts:
                    alts.append(piece)
            elif latin(piece) >= 3 and norm(piece) not in [norm(e) for e in english]:
                english.append(piece)
    return korean, english, alts


# Names on a publisher's credit that are its own arrangements of a song —
# choir settings, vocal guides, cover bands — and nobody a song is known by.
HOUSE_CREDIT = re.compile(r"(?i)choral|praisevocals|praisecharts|worship initiative|g3 worship|worship circle|"
                          r"stowtown|simple hymns|traditional|house of worship|kids|lifeway|nineties|^arr\b|^orch\b|^/")


def known_by(originals, writers):
    """Whose recording a translated song is known by, from the recordings
    its publisher lists with it: the writer's own where the writer sings
    it, else the first listed. 「Jane Doe / Some Conference」 is Jane Doe.
    It is a recording, not surely the first — the publisher lists what
    sells; and the writers do not say it either: they come in the
    publisher's order, and a song four people wrote goes by one singer's
    name (2026-11-29). A credit that is no name says nothing: the page
    read past its end, or the publisher's own arrangement."""
    names = []
    for o in originals:
        credit = o.get("by") or ""
        name = tidy(re.split(r"\s+/\s+", credit)[0])
        if name and len(credit) <= 60 and "\n" not in credit and not HOUSE_CREDIT.search(name) and name not in names:
            names.append(name)
    return next((n for n in names if norm(n) in {norm(w) for w in writers}), names[0] if names else None)


def load_translations(config, review):
    spec = config.get("translations")
    path = at(config, spec["file"]) if spec else None
    if not path or not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        records = [json.loads(line) for line in f if line.strip()]
    # A theme is one the publisher files several songs under; anything else
    # on the page is not a theme.
    theme_counts = Counter(t for r in records for t in set(r.get("themes", [])))
    by_song = defaultdict(list)
    for r in records:
        if r.get("language") and r["language"] != "Korean":
            continue  # a set's song in another language: not a translation here
        by_song[r.get("ccli") or f"id{r['id']}"].append(r)
    mentions = []
    for _, group in by_song.items():
        group.sort(key=lambda r: ("simplified" in r["title"].lower(), r["id"]))
        korean, english, alts = translation_names([r["title"] for r in group])
        if not korean:
            review.append(f"translation without a Korean title: {group[0]['title']}")
            continue
        first = group[0]
        if not english:
            original = next((o["title"] for o in first.get("originals", [])), None)
            if original:
                english.append(re.sub(r"\s*\(\s*simplified\s*\)\s*$", "", original, flags=re.I))
        key = parse_key(first["key"]) if first.get("key") else None
        themes = [t for t in first.get("themes", []) if theme_counts[t] >= 3]
        mentions.append(reference_mention(
            spec.get("id", "pc"), korean, alts=alts, english=english, by=list(first.get("authors", [])),
            known_by=known_by(first.get("originals", []), first.get("authors", [])),
            orig=[key_name(key)] if key else [], ccli=first.get("ccli"), themes=themes,
            refs=[{"src": spec.get("id", "pc"), "id": r["id"]} for r in group]))
    return mentions


# Words in a credit that make it a source, not a person: 「…의 《…》 수록
# 선율」「옛 캐럴」「…의 개정본」「… 편곡」.
NOT_A_PERSON = re.compile(r"[《》()\[\]\d]|의$|선율|캐럴|찬송|성가|민요|전통|곡조|수록|개작|개정|편곡|의역|번역|미상|원문|시편가|교회|"
                          r"찬미가|가사|노래")


def person_like(name):
    name = tidy(name)
    return 2 <= len(name) <= 20 and hangul(name) >= 2 and not latin(name) and not NOT_A_PERSON.search(name) \
        and len(name.split()) <= 5


def hymn_people(record):
    """Who wrote the words and the music: the page's named people, else the
    people its credit line names — 「작곡: 가나다; 작사: 라마바」 — leaving
    out tunes taken from a book, arrangers and paraphrasers."""
    if "credit" not in record:  # read before credits were kept as printed
        return list(record.get("words", [])), [m for m in record.get("music", []) if person_like(m)]
    found = {"작사": [], "작곡": []}
    label = None
    for part in re.split(r"\s*;\s*", record["credit"] or ""):
        m = re.match(r"^(작사|작곡)\s*:\s*(.*)$", part)
        if m:
            label, part = m.group(1), m.group(2)
        if label:
            name = part.split(",")[0].strip()
            if person_like(name) and name not in found[label]:
                found[label].append(name)
    return (list(record.get("lyricist") or []) or found["작사"],
            list(record.get("composer") or []) or found["작곡"])


def hymn_credit(record):
    """The hymn's credits as the hymnal prints them, each line whole: a
    tune's source when no one is named (「…의 《…》 수록 선율」), arrangers
    and translators with it. The user asked for them so, 2026-11-19."""
    if "credit" not in record:
        return None
    parts = {"작사": [], "작곡": []}
    label = None
    for part in re.split(r"\s*;\s*", record["credit"] or ""):
        m = re.match(r"^(작사|작곡)\s*:\s*(.*)$", part)
        if m:
            label, part = m.group(1), m.group(2)
        if label and part.strip():
            parts[label].append(part.strip())
    words = "; ".join(parts["작사"]) or ", ".join(record.get("lyricist") or [])
    music = "; ".join(parts["작곡"]) or ", ".join(record.get("composer") or [])
    credit = {k: v for k, v in (("words", words), ("music", music)) if v}
    return credit or None


# ---------------------------------------------------------------------------
# Bible passages: printed over a song, given by an index of the originals,
# or judged by Claude — each checked against the bundled 개역한글
# (Resources/bible-krv, the app's own text and numbering).

SHORT_BOOKS = {
    "창": "GEN", "출": "EXO", "레": "LEV", "민": "NUM", "신": "DEU", "수": "JOS", "삿": "JDG", "룻": "RUT",
    "삼상": "1SA", "삼하": "2SA", "왕상": "1KI", "왕하": "2KI", "대상": "1CH", "대하": "2CH", "스": "EZR",
    "느": "NEH", "에": "EST", "욥": "JOB", "시": "PSA", "잠": "PRO", "전": "ECC", "아": "SNG", "사": "ISA",
    "렘": "JER", "애": "LAM", "겔": "EZK", "단": "DAN", "호": "HOS", "욜": "JOL", "암": "AMO", "옵": "OBA",
    "욘": "JON", "미": "MIC", "나": "NAM", "합": "HAB", "습": "ZEP", "학": "HAG", "슥": "ZEC", "말": "MAL",
    "마": "MAT", "막": "MRK", "눅": "LUK", "요": "JHN", "행": "ACT", "롬": "ROM", "고전": "1CO", "고후": "2CO",
    "갈": "GAL", "엡": "EPH", "빌": "PHP", "골": "COL", "살전": "1TH", "살후": "2TH", "딤전": "1TI",
    "딤후": "2TI", "딛": "TIT", "몬": "PHM", "히": "HEB", "약": "JAS", "벧전": "1PE", "벧후": "2PE",
    "요일": "1JN", "요이": "2JN", "요삼": "3JN", "유": "JUD", "계": "REV", "계시록": "REV",
}
# The index writes 「Psalm 23」 where the bundled text names the book Psalms.
ENGLISH_ALIASES = {"Psalm": "PSA", "Psalms": "PSA", "Song of Songs": "SNG", "Canticles": "SNG", "Revelations": "REV"}


class Bible:
    """Book names, chapters and verses as the bundled 개역한글 has them."""

    def __init__(self, folder):
        self.verses = {}   # code → chapter → verse → text
        self.names = dict(SHORT_BOOKS)
        self.english = dict(ENGLISH_ALIASES)
        self.english_names = {}
        for path in glob.glob(os.path.join(folder, "*.json")):
            code = os.path.splitext(os.path.basename(path))[0]
            book = json.load(open(path, encoding="utf-8"))
            self.verses[code] = {c["chapter"]: {v["v"]: v["t"] for v in c["verses"]} for c in book["chapters"]}
            self.names[book["book"]] = code
            self.english[book["bookEnglish"]] = code
            self.english_names[code] = book["bookEnglish"]
        names = "|".join(sorted(map(re.escape, self.names), key=len, reverse=True))
        # A book named, then perhaps its English name or abbreviation as the
        # hymnal prints it beside (「시편 Psalms 18 : 1~2」), then a number.
        self.head = re.compile(r"(?<![가-힣])(" + names + r")\s*(?:[A-Za-z]+\.?\s*)?(?=\d)")
        english = "|".join(sorted(map(re.escape, self.english), key=len, reverse=True))
        self.english_ref = re.compile(r"\b(" + english + r")\s+(\d{1,3})(?::(\d{1,3}(?:\s*-\s*\d{1,3})?))?")

    def english_name(self, code):
        """The name the collector asks the index with (collect-song-facts.py)."""
        return self.english_names[code]

    def numbers(self, verses):
        return [int(n) for n in re.findall(r"\d+", verses or "")]

    def has(self, code, chapter, verses=None):
        chapters = self.verses.get(code, {})
        if chapter not in chapters:
            return False
        last = max(chapters[chapter])
        return all(1 <= n <= last for n in self.numbers(verses))

    def text(self, code, chapter, verses=None, margin=1):
        """The words of a passage, a verse either side; the chapter for none."""
        chapter_verses = self.verses.get(code, {}).get(chapter, {})
        numbers = self.numbers(verses)
        if not numbers:
            return " ".join(chapter_verses.values())
        low, high = min(numbers) - margin, max(numbers) + margin
        return " ".join(t for v, t in chapter_verses.items() if low <= v <= high)


REF_NUMBERS = re.compile(r"(\d{1,3})\s*(?:[:：]\s*(\d{1,3}(?:\s*[-~–]\s*\d{1,3})?(?:\s*,\s*\d{1,3}"
                         r"(?:\s*[-~–]\s*\d{1,3})?(?!\s*[:：\d]))*))?\s*(?:편|장)?")
REF_NEXT = re.compile(r"\s*[,;]\s*(?=\d{1,3}\s*[:：])")


def tidy_verses(verses):
    if not verses:
        return None
    return re.sub(r"(?<!\d)0+(?=\d)", "", re.sub(r"\s+", "", re.sub(r"[~–]", "-", verses)))


def printed_passages(line, bible, review, where):
    """The passages a printed line names, anywhere in it — 「(Ps 시 100:1)」,
    「A Song of Light (LK 눅 2:10)」, 「사 40:21, 27:31」 — as (code,
    chapter, verses). A chapter or verse the Bible does not have is left
    out and said; 「40:21, 27:31」, a dash misread as a colon, is read as
    40:21 and 40:27-31 when only that exists."""
    out = []
    pos = 0
    while True:
        m = bible.head.search(line, pos)
        if not m:
            break
        code, p, chapter_before = bible.names[m.group(1)], m.end(), None
        while True:
            n = REF_NUMBERS.match(line, p)
            if not n:
                break
            chapter, verses = int(n.group(1)), tidy_verses(n.group(2))
            if bible.has(code, chapter, verses):
                out.append((code, chapter, verses))
                chapter_before = chapter
            elif (chapter_before and verses and verses.isdigit() and chapter < int(verses)
                  and bible.has(code, chapter_before, f"{chapter}-{verses}")):
                out.append((code, chapter_before, f"{chapter}-{verses}"))
                review.append(f"scripture read as a range: {where}: {line!r} → {code} {chapter_before}:{chapter}-{verses}")
            elif (verses and re.fullmatch(r"\d\d", verses) and verses[0] < verses[1]
                  and bible.has(code, chapter, f"{verses[0]}-{verses[1]}")):
                # 「사 55:67」 under a title naming 55:6-7: the dash lost in the reading.
                out.append((code, chapter, f"{verses[0]}-{verses[1]}"))
                review.append(f"scripture read as a range: {where}: {line!r} → {code} {chapter}:{verses[0]}-{verses[1]}")
            else:
                review.append(f"scripture not in the Bible, left out: {where}: {line!r} ({code} {chapter}:{verses or ''})")
            p = n.end()
            k = REF_NEXT.match(line, p)
            if not k:
                break
            p = k.end()
        pos = max(p, m.end())
    return out


def english_words(text):
    return "".join(c for c in unicodedata.normalize("NFKD", text or "").lower() if c.isascii() and c.isalnum())


def load_scripture_index(config, bible, review):
    """An index of the originals by title: normalised English title → the
    texts so titled, each with its author, the passages it is tied to and
    how many hymnals print it (collect-song-facts.py scripture). Only once
    every chapter has been asked: in part, the one text of a title found so
    far may not be the song's (a hymn tied to Genesis 1 by another text of
    its name, the sweep not past Genesis yet)."""
    spec = config.get("scripture")
    path = at(config, spec["file"]) if spec else None
    index = defaultdict(dict)
    if not path or not os.path.exists(path):
        return index
    records, chapters = [], set()
    for line in open(path, encoding="utf-8"):
        try:
            record = json.loads(line)
        except ValueError:
            continue
        records.append(record)
        if ":" not in record.get("ref", ":"):
            chapters.add(record["ref"])
    every = sum(len(book) for book in bible.verses.values())
    by_author = defaultdict(dict)
    if len(chapters) < every:
        review.append(f"scripture index not used yet: {len(chapters)} of {every} chapters asked")
        return index, by_author
    # Each answer gives a text's references within the passage asked only;
    # a text's own are all its answers' together.
    texts = {}
    for record in records:
        for text in record.get("texts", []):
            title, link = text.get("title"), text.get("link")
            if not (title and link and text.get("refs")):
                continue
            kept = texts.setdefault(link, dict(text, refs=[]))
            for ref in re.split(r"\s*;\s*", text["refs"]):
                if ref and ref not in kept["refs"]:
                    kept["refs"].append(ref)
    for link, text in texts.items():
        text["refs"] = "; ".join(text["refs"])
        index[english_words(text["title"])][link] = text
        for name in surnames([text.get("author") or ""]):
            by_author[name][link] = text
    return index, by_author


def cited_surnames(config):
    """A hymn's writers by their English names, from the writers' pages its
    hymnal page cites (collect-song-facts.py hymnal, 「Ken_Thomas」 → ken):
    the credits give them transliterated, which an English index cannot
    match."""
    spec = config.get("hymnal")
    path = at(config, spec["file"]) if spec else None
    out = {}
    if not path or not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8"):
        try:
            record = json.loads(line)
        except ValueError:
            continue
        names = set()
        for slug in record.get("people", []):
            parts = slug.split("_")
            word = english_words("".join(parts[:-1]) if len(parts) > 1 else parts[0])
            if len(word) >= 3:
                names.add(word)
        if names:
            out[record["id"]] = names
    return out


def surnames(names):
    out = set()
    for name in names or []:
        if latin(name) < 3:
            continue
        # 「Kethe, William, d. 1594」 → kethe; 「Chris Tomlin」 → tomlin.
        first = name.split(",")[0].strip() if "," in name else name.strip().split(" ")[-1]
        word = english_words(first)
        if len(word) >= 3:
            out.add(word)
    return out


def index_text(song, index, by_author, writers, review):
    """The original's text in the index: of the song's English title — by
    its author when the song's writers are known in English; else the one
    most hymnals print, when it is far the most (a title of one or two
    words needs its author: too many songs share it). With no text of that
    title, the author's text whose title is nearest, when it is close — an
    English hymnal title and the index's first line differ a little."""
    for title in song.get("english", []):
        hits = sorted(index.get(english_words(title), {}).values(), key=lambda t: -t.get("hymnals", 0))
        if hits:
            chosen = next((t for t in hits if surnames([t.get("author") or ""]) & writers), None) if writers else None
            if chosen:
                return chosen
            if len(title.split()) <= 2:
                continue
            if len(hits) == 1 or hits[0].get("hymnals", 0) >= 3 * max(1, hits[1].get("hymnals", 0)):
                return hits[0]
            review.append(f"scripture index, title shared, none taken: {song['title']} / {title} ({len(hits)} texts)")
            continue
        if writers and len(title.split()) >= 3:
            from difflib import SequenceMatcher
            want = english_words(title)
            near = [(SequenceMatcher(None, want, english_words(t.get("title"))).ratio(), t.get("hymnals", 0), t)
                    for name in writers for t in by_author.get(name, {}).values()]
            near = [n for n in near if n[0] >= 0.75]
            if near:
                return max(near, key=lambda n: (n[0], n[1]))[2]
    return None


def index_passages(song, index, by_author, bible, review, cited=None):
    """The passages the index ties to this song's English original
    (index_text): the three chapters it cites most verses of — a hymn
    that paraphrases a psalm cites the psalm whole, one it only touches
    a verse — each with its widest reference."""
    chosen = index_text(song, index, by_author, surnames(song.get("by")) | (cited or set()), review)
    if not chosen:
        return []
    by_chapter = {}
    for m in bible.english_ref.finditer(chosen["refs"]):
        code = bible.english[m.group(1)]
        chapter, verses = int(m.group(2)), tidy_verses(m.group(3))
        if not bible.has(code, chapter, verses):
            continue
        numbers = bible.numbers(verses)
        span = (max(numbers) - min(numbers) + 1) if numbers else min(len(bible.verses[code][chapter]), 12)
        # (widest reference, its span, verses cited in all)
        widest, widest_span, total = by_chapter.get((code, chapter), (None, 0, 0))
        if span > widest_span:
            widest, widest_span = verses, span
        by_chapter[(code, chapter)] = (widest, widest_span, total + span)
    ranked = sorted(by_chapter.items(), key=lambda kv: -kv[1][2])[:3]
    return [(code, chapter, verses) for (code, chapter), (verses, _, _) in ranked]


def load_judged(config):
    """Claude's judgements, by song id (judge-song-scripture.py)."""
    spec = config.get("scripture_judged")
    path = at(config, spec["file"]) if spec else None
    out = {}
    if not path or not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8"):
        try:
            record = json.loads(line)
        except ValueError:
            continue
        out[record["id"]] = record
    return out


def load_read_themes(config):
    """What Claude read each song to be about, by song id
    (judge-song-themes.py). A song judged twice goes by the later — but
    a later "unknown" does not take away a reading: a page that could
    not be read says nothing against what was known of the song."""
    spec = config.get("themes_read") or {"file": "catalog/themes-claude.jsonl"}
    path = at(config, spec["file"])
    out = {}
    if not os.path.exists(path):
        return out
    for line in open(path, encoding="utf-8"):
        try:
            record = json.loads(line)
        except ValueError:
            continue
        earlier = out.get(record["id"])
        if earlier and earlier.get("themes") and not (record.get("themes") and record.get("basis") != "unknown"):
            continue
        out[record["id"]] = record
    return out


def apply_read_themes(config, songs, aliases):
    """Each song's `read`: the themes Claude read it to be about, and how
    it came to say them — `how` "lyrics" (the lyric lines under `video`,
    or printed on the chart page `chart`) or "known" (no lyrics given; it
    knows the song) — with when, by what and its note of a few words. Beside `themes`, never in it: `themes` is
    what a hymnal or a publisher files the song under. Nothing for a song
    it did not know. Returns the counts."""
    by_id = {}
    for sid, record in load_read_themes(config).items():
        by_id.setdefault(aliases.get(sid, sid), record)
    counts = Counter()
    for song in songs:
        song.pop("read", None)
        record = by_id.get(song["id"])
        if not record:
            continue
        counts["judged"] += 1
        if record.get("basis") not in ("lyrics", "known") or not record.get("themes"):
            counts["unknown"] += 1
            continue
        read = {"themes": record["themes"][:3], "how": record["basis"]}
        if record.get("confidence") == "medium":
            read["medium"] = True
        source = record.get("from") or ""
        if record["basis"] == "lyrics" and source.startswith("video:"):
            read["video"] = source[len("video:"):]
        elif record["basis"] == "lyrics" and source.startswith("chart:"):
            read["chart"] = source[len("chart:"):]
            counts["lyrics, from a chart"] += 1
        for key, name in (("note", "note"), ("at", "at"), ("model", "by")):
            if record.get(key):
                read[name] = record[key]
        song["read"] = read
        counts[record["basis"]] += 1
    return counts


def cmd_themes(config, out_path):
    """Claude's readings as they stand, into the catalog as it stands —
    nothing else of it changes, and no id."""
    out_path = out_path or default_out()
    with open(out_path, encoding="utf-8") as f:
        catalog = json.load(f)
    counts = apply_read_themes(config, catalog["songs"], {})
    write_catalog(catalog, out_path)
    print(json.dumps({"out": os.path.abspath(out_path), "bytes": os.path.getsize(out_path), **counts},
                     ensure_ascii=False, indent=1))


def bigrams(text):
    letters = "".join(c for c in text if "가" <= c <= "힣")
    return {letters[i:i + 2] for i in range(len(letters) - 1)}


def words_in(song, bible, code, chapter, verses):
    """Whether a title of the song is in the passage's words: most of its
    letter pairs there, a verse either side. 개역한글's wording is not
    개역개정's, so a quote of the newer text can fail this and stays a
    judgement; one that passes is the verse's own words."""
    text = bigrams(bible.text(code, chapter, verses))
    for name in [song["title"]] + song.get("variants", []):
        pairs = bigrams(re.sub(r"\(.*?\)", "", name))
        if len(pairs) >= 3 and len(pairs & text) / len(pairs) >= 0.7:
            return True
    return False


def apply_bible(config, songs, review, aliases):
    """Each song's `bible`: the passages printed over it first, then a quote
    of Claude's whose words the passage has, the original's passages from
    the index, and the rest of Claude's judgement — one entry a chapter,
    four at most. Replaces the printed lines (`scripture`)."""
    bible = Bible(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "bible-krv"))
    index, by_author = load_scripture_index(config, bible, review)
    cited = cited_surnames(config)
    judged = load_judged(config)
    by_id = {}
    for sid, record in judged.items():
        by_id.setdefault(aliases.get(sid, sid), record)
    counts = Counter()
    for song in songs:
        entries = []
        for line in song.pop("scripture", []):
            for code, chapter, verses in printed_passages(line, bible, review, song["title"]):
                entries.append({"b": code, "c": chapter, "v": verses, "how": "printed", "from": "chart"})
        claude_sure, claude_rest = [], []
        for p in (by_id.get(song["id"]) or {}).get("passages", []):
            verses = tidy_verses(p.get("verses"))
            if not bible.has(p["book"], p["chapter"], verses):
                review.append(f"scripture judged, not in the Bible: {song['title']}: {p['book']} {p['chapter']}:{verses or ''}")
                continue
            entry = {"b": p["book"], "c": p["chapter"], "v": verses, "how": p["relation"], "from": "claude"}
            if p.get("confidence") == "medium":
                entry["medium"] = True
            if p["relation"] == "quote" and words_in(song, bible, p["book"], p["chapter"], verses):
                entry["sure"] = True
                claude_sure.append(entry)
            else:
                claude_rest.append(entry)
        indexed = [{"b": code, "c": chapter, "v": verses, "how": "motif", "from": "index"}
                   for code, chapter, verses in index_passages(song, index, by_author, bible, review,
                                                               cited.get(song.get("hymn")))]
        kept, seen = [], set()
        # The original's passages, from its own index, before any judgement
        # of Claude's: most hymns here are English hymns, and the index
        # says what their words are built on.
        for entry in entries + indexed + claude_sure + claude_rest:
            if (entry["b"], entry["c"]) in seen or len(kept) == 4:
                continue
            seen.add((entry["b"], entry["c"]))
            if not entry["v"]:
                del entry["v"]
            kept.append(entry)
            counts[entry["from"] + (" sure" if entry.get("sure") else "")] += 1
        if kept:
            song["bible"] = kept
            counts["songs"] += 1
    review.append("bible: " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
    return counts


def apply_song_info(config, songs, review, aliases=None):
    """The team's 곡 정보 — the team sheet's hidden 곡정보 tab, exported as
    JSON rows or CSV — laid over the songs: a 원키, a 빠르기 and tags a
    signed-up member saved in the app (SongInfoTab). Each song's latest
    row counts; matched by the catalog id the row was saved with (column
    2) — through `aliases` when that song has since merged into another —
    else by title, as the app's song id is the title without spacing. A
    row naming no song here is reported, not added."""
    spec = config.get("song_info")
    path = at(config, spec["file"]) if spec else None
    if not path or not os.path.exists(path):
        return 0
    with open(path, encoding="utf-8") as f:
        text = f.read()
    try:
        rows = json.loads(text)
    except ValueError:
        rows = list(csv.reader(text.splitlines()))
    latest, order = {}, []
    for row in rows:
        cells = [str(c).strip() for c in row] + [""] * 8
        song_id, title = cells[0], cells[2]
        if not song_id or song_id == "곡 id" or not title:
            continue
        if song_id not in latest:
            order.append(song_id)
        latest[song_id] = {"title": title, "catalog": cells[1], "key": cells[3], "tempo": cells[4],
                           "tags": [t.strip() for t in re.split(r"[,#·]", cells[5]) if t.strip()]}
    by_name = {}
    for song in songs:
        for name in [song["title"]] + song.get("variants", []):
            by_name.setdefault(norm(name), song)
    by_id = {song["id"]: song for song in songs if "id" in song}
    aliases = aliases or {}
    applied = 0
    for song_id in order:
        info = latest[song_id]
        catalog_id = aliases.get(info["catalog"], info["catalog"])
        song = by_id.get(catalog_id) or by_name.get(norm(info["title"])) or by_name.get(norm(song_id))
        if song is None:
            review.append(f"song info, no song: {info['title']}")
            continue
        if info["key"]:
            song["originalKey"] = info["key"]
        if info["tempo"]:
            song["tempo"] = info["tempo"]
        if info["tags"]:
            song["tags"] = info["tags"]
        applied += 1
    return applied


def load_hymnal(config, review):
    spec = config.get("hymnal")
    path = at(config, spec["file"]) if spec else None
    if not path or not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        records = [json.loads(line) for line in f if line.strip()]
    older = spec.get("unified", {}).get("id")
    mentions = []
    for r in records:
        key = parse_key(r["key"]) if r.get("key") else None
        places = [(spec["id"], r["id"])] + ([(older, r["unified"])] if older and r.get("unified") else [])
        words, music = hymn_people(r)
        mentions.append(reference_mention(
            spec["id"], r["title"], english=[r["english"]] if r.get("english") else [],
            by=words + [m for m in music if m not in words],
            hymn=r["id"], keys=[key_name(key)] if key else [], orig=[key_name(key)] if key else [],
            themes=list(r.get("topics", [])), time=r.get("time"), places=places,
            refs=[{"src": spec["id"], "id": r["id"]}], unified=r.get("unified"), credit=hymn_credit(r)))
    return mentions


def english_agrees(a, b):
    """Two English titles of one original: the same once spacing and
    punctuation are gone, one the other with its subtitle cut, or a long
    one a letter or two misread."""
    a, b = norm(a), norm(b)
    if len(a) < 4 or len(b) < 4:
        return False
    return a == b or a.startswith(b) or b.startswith(a) or \
        (min(len(a), len(b)) >= 10 and edit_distance(a, b, 2) <= 2)


def voted_title(titles):
    """The title most sources give a song — its Korean title, where any
    source titles it in Korean: that is what it is sung as here, and its
    English name stays a name of it (`english`, `variants`). The count
    alone gave such a song to the English: a store lists a team's albums
    in English, track after track, and five albums outvoted the songbook
    (「For This Purpose」 for 「세상 권세 멸하시러」; user, 2026-11-29). A
    song no source titles in Korean keeps its English title — a Korean
    line beside it is a second title, not its name."""
    korean = [t for t in titles if hangul(t)]
    return max(korean or titles, key=lambda t: (titles[t], t.count(" "), -len(t), t))


def attach_references(references, mentions, clusters, review, merges):
    """Each reference joins the song its title names when nothing it knows
    disagrees — another English original, another hymn number — or stands
    alone. A title the hymnal gives two hymns joins by number only; an
    English title alone joins nothing."""
    by_title = defaultdict(set)
    for root, ids in clusters.items():
        for i in ids:
            m = mentions[i]
            for t in [m["title"]] + m["alts"]:
                if len(norm(t)) >= 2:
                    by_title[norm(t)].add(root)
    hymnal_titles = Counter(norm(r["title"]) for r in references if r["hymn"])

    def facts(root):
        group = [mentions[i] for i in clusters[root]]
        # A title in Latin letters is an English one too: 「Abcd」 a team
        # filed under its own name.
        latin_titles = {t for m in group for t in [m["title"]] + m["alts"] if latin(t) >= 3 and not hangul(t)}
        english = {e for m in group for e in m["english"] if clean_english(e, frozenset())}
        return (english | latin_titles, {norm(b) for m in group for b in m["by"]},
                {m["hymn"] for m in group if m["hymn"]}, any(m.get("reference") for m in group))

    for ref in references:
        candidates = set()
        for t in [ref["title"]] + ref["alts"]:
            candidates |= by_title.get(norm(t), set())
        how = "title"
        if not candidates and ref["hymn"]:
            # 「노래할찌라」 for 「노래할지라」: a hymn's long title a letter or two
            # off, when the chart gives its number or its original.
            how = "near title"
            key = norm(ref["title"])
            numbers = {ref["hymn"], ref.get("unified")}
            for t, roots in by_title.items():
                if len(key) >= 6 and t[:1] == key[:1] and abs(len(t) - len(key)) <= 2 and \
                        (edit_distance(t, key, 2) <= 2 or (t.startswith(key) and len(t) - len(key) <= 3)):
                    for root in roots:
                        english, _, hymns, _ = facts(root)
                        if hymns & numbers or any(english_agrees(a, b) for a in ref["english"] for b in english):
                            candidates.add(root)
        # Not by the English title alone: two Korean translations of one
        # original are two songs (「같은 원곡」 links them), as in the app.
        fitting = []
        for root in candidates:
            english, by, hymns, taken = facts(root)
            if taken:
                continue  # a song another reference already is
            if ref["hymn"]:
                numbers = {ref["hymn"], ref.get("unified")}
                if hymnal_titles[norm(ref["title"])] > 1 and not hymns & numbers:
                    continue  # a title two hymns share: the number decides
                if hymns and not hymns & numbers:
                    # A chart's own number for the hymn — another edition's —
                    # against the hymnal's title, word for word: the title.
                    review.append(f"hymn {ref['hymn']} {ref['title']}: joined by title; a chart said 찬송가 {sorted(hymns)}")
            # A hymn's title, word for word, is the hymn: its English names
            # differ — the first line, the title, a translation of the Korean.
            if ref["hymn"]:
                fitting.append(root)
                continue
            if ref["english"] and english and not any(english_agrees(a, b) for a in ref["english"] for b in english) \
                    and not {norm(b) for b in ref["by"]} & by:
                review.append(f"kept apart: {ref['title']} ({'; '.join(ref['english'])}) — the song so titled is "
                              f"({'; '.join(sorted(english)[:2])})")
                continue
            fitting.append(root)
        index = len(mentions)
        mentions.append(ref)
        if len(fitting) == 1:
            clusters[fitting[0]].append(index)
            merges.append(f"{ref['src']} by {how}: {ref['title']} = {mentions[clusters[fitting[0]][0]]['title']}")
        else:
            if len(fitting) > 1:
                review.append(f"{ref['src']} {ref['title']}: {len(fitting)} songs fit, joined to none")
            # Another song already has this title — 「가나다 노래」 is a hymn
            # and a newer song's translation. Standing alone under it would
            # make the title name two songs, and the app would join neither;
            # so a translation keeps its original's name beside it.
            # Only where the title itself is the other song's. A second
            # title that is — 「새 노래 (가나다 노래)」, a new song quoting a
            # hymn — is left off instead: it is the hymn's name, and the
            # song's own title names it alone (2026-11-29: the original
            # was put beside a title nothing else had).
            # (The original's name, brackets of its own and all, and not
            # the publisher's second Korean title: 「가나다 노래 (새 후렴)」
            # reads as the hymn with a note, and was joined to it.)
            if by_title.get(norm(ref["title"])):
                if not ref["hymn"] and ref["english"]:
                    ref["alts"] = [ref["title"]] + ref["alts"]
                    ref["title"] = f"{ref['title']} ({ref['english'][0]})"
            elif not ref["hymn"]:
                ref["alts"] = [a for a in ref["alts"] if not by_title.get(norm(a))]
            clusters[index] = [index]


# ---------------------------------------------------------------------------
# Song ids that stay: a registry beside the config (catalog/ids.json) keeps
# each id with what identified its song, and a rebuild gives a song the id
# of whatever it is still identified by. Ids are stored outside the
# catalog — in the team sheet's 곡정보 rows, in charts' PDF stamps — so
# an id handed out once is never handed to another song.

# What identifies a song, and how strongly: a songbook's or the hymnal's
# number, a CCLI number and a blog post are the song's alone; a title can
# be two songs'. So is a recording on a named album: two English classics
# of one title (two writers' 「Morning Song」) have no number or post,
# and by title alone took new ids at every build (2026-11-28).
ID_WEIGHTS = {"h": 6, "c": 6, "b": 5, "p": 3, "r": 3, "a": 2, "t": 2, "v": 1}
ID_MIN_SCORE = 2


def id_keys(song):
    keys = {f"t:{norm(song['title'])}"}
    keys |= {f"v:{norm(v)}" for v in song.get("variants", []) if len(norm(v)) >= 3}
    if song.get("hymn"):
        keys.add(f"h:{song['hymn']}")
    if song.get("ccli"):
        keys.add(f"c:{song['ccli']}")
    keys |= {f"b:{b['book']}:{b['no']}" for b in song.get("books", []) if b.get("no")}
    keys |= {f"p:{c['src']}:{c['post']}" for c in song.get("charts", []) if c.get("post") is not None}
    keys |= {f"a:{a['video']}" for a in song.get("albums", []) if a.get("video")}
    keys |= {f"a:{x['video']}" for x in song.get("sung", []) if x.get("video")}
    # A track by its title and by its number on the album: the number holds
    # when the song is joined into another and takes that one's title; the
    # title, where an album gives two tracks one number.
    for r in song.get("releases", []):
        if r.get("src") and r.get("album"):
            keys.add(f"r:{r['src']}:{norm(r['album'])}:{norm(song['title'])}")
            if r.get("no"):
                keys.add(f"r:{r['src']}:{norm(r['album'])}:{r['no']}")
    return keys


def id_conflict(new_keys, old_keys):
    """Another hymn number, another CCLI number, another number in the same
    songbook: another song, whatever its title."""
    for kind in ("h", "c"):
        a = {k for k in new_keys if k.startswith(kind + ":")}
        b = {k for k in old_keys if k.startswith(kind + ":")}
        if a and b and not a & b:
            return True
    def places(keys):
        out = defaultdict(set)
        for k in keys:
            if k.startswith("b:"):
                _, book, no = k.split(":", 2)
                out[book].add(no)
        return out
    new_places, old_places = places(new_keys), places(old_keys)
    return any(book in old_places and not nos & old_places[book] for book, nos in new_places.items())


def seed_registry(previous):
    """The registry a catalog already handed out: its ids, as they are."""
    registry = {"next": 1, "songs": {}, "aliases": dict(previous.get("aliases", {}))}
    for song in previous.get("songs", []):
        registry["songs"][song["id"]] = sorted(id_keys(song))
        m = re.match(r"^c(\d+)$", song["id"])
        if m:
            registry["next"] = max(registry["next"], int(m.group(1)) + 1)
    return registry


# Keys that are one song's alone, when no other id has them: what may
# carry an id over, or make an old id another's alias. A title or a video
# (a medley's, a service's) is evidence, never enough by itself.
OWN_KINDS = ("h", "c", "b", "p", "r")


def assign_ids(songs, registry):
    """Gives each song an id from the registry, or a new one, and returns
    the registry updated and a count of what happened.

    A key several ids share counts for each a share of its weight (a
    medley post, a service video). A song keeps an old id only where some
    key of theirs is that id's alone — or, for an id that was live in the
    last build, where its title still is. A retired id comes back only by
    a key of its own, never by a title another song happens to share. An
    old id whose own key now sits with a song that kept another id merged
    into it: an alias."""
    by_key = defaultdict(set)
    for sid, keys in registry["songs"].items():
        for k in keys:
            by_key[k].add(sid)
    live_before = set(registry.get("live", registry["songs"]))
    song_keys = [id_keys(s) for s in songs]
    pairs, own_hits = [], {}
    for index, keys in enumerate(song_keys):
        score, own = Counter(), defaultdict(set)
        for k in keys:
            holders = by_key.get(k, ())
            kind = k.split(":", 1)[0]
            # A key a live id shares only with retired ids is the live
            # id's: a retired twin (an id the song once took and lost)
            # must not make the song's own number nobody's.
            # Its weight is shared among those it is theirs: twelve twins
            # had split one song's number to nothing (2026-11-28).
            owners = {sid for sid in holders if sid in live_before} or holders
            for sid in holders:
                score[sid] += ID_WEIGHTS[kind] / (len(owners) if sid in owners else len(holders))
                if len(owners) == 1 and sid in owners:
                    own[sid].add(kind)
        for sid, value in score.items():
            if value < ID_MIN_SCORE or id_conflict(keys, set(registry["songs"][sid])):
                continue
            kinds = own[sid]
            if kinds & set(OWN_KINDS) or (sid in live_before and kinds & {"t", "a"}):
                pairs.append((value, index, sid))
                own_hits[(index, sid)] = kinds
    pairs.sort(key=lambda x: (-x[0], x[1], x[2]))
    given, taken = {}, set()
    for value, index, sid in pairs:
        if index not in given and sid not in taken:
            given[index] = sid
            taken.add(sid)
    counts = Counter()
    for index, song in enumerate(songs):
        if index in given:
            song["id"] = given[index]
            counts["kept"] += 1
        else:
            song["id"] = f"c{registry['next']:04d}"
            registry["next"] += 1
            counts["new"] += 1
    # An old id left with no song whose own number or post is now another
    # song's: the two merged.
    for value, index, sid in pairs:
        if sid not in taken and sid not in registry["aliases"] and own_hits[(index, sid)] & set(OWN_KINDS):
            registry["aliases"][sid] = songs[index]["id"]
            counts["merged"] += 1
    # A retired id whose own keys and title all sit with one song now:
    # that song, under an id it took when this one was lost — an alias, so
    # what was stored under it still reaches the song. (Without the title,
    # a medley post's other song would be taken for it.)
    # An alias made before a rule that now calls the two songs apart (two
    # numbers in one songbook, 11-20) may be re-pointed the same way.
    live_keys = {song["id"]: song_keys[i] for i, song in enumerate(songs)}
    # A song's title and its other titles are one kind of name here: a song
    # joined into another lives on as its other title.
    def named(keys):
        return set(keys) | {"t:" + k[2:] for k in keys if k.startswith("v:")}
    named_keys = [named(ks) for ks in song_keys]
    for sid, keys in registry["songs"].items():
        if sid in taken:
            continue
        target = registry["aliases"].get(sid)
        if target is not None and not (target in live_keys and id_conflict(set(keys), live_keys[target])):
            continue
        own_keys = {k for k in keys if k.split(":", 1)[0] in OWN_KINDS}
        if sid in live_before:
            # A song of the last build joined into another (two titles of
            # one song, 11-28): what it alone was known by — its videos,
            # albums, posts — is in that one now; its title, when it had
            # nothing else. (A medley post is two ids': no such key.)
            alone = {k for k in keys if by_key.get(k) == {sid} and k[0] not in "tv"}
            own_keys = alone or {k for k in keys if k.startswith("t:")}
        elif own_keys:
            own_keys |= {k for k in keys if k.startswith("t:")}
        if not own_keys:
            continue
        homes = [i for i, ks in enumerate(named_keys) if own_keys <= ks]
        if len(homes) == 1 and songs[homes[0]]["id"] != sid:
            registry["aliases"][sid] = songs[homes[0]]["id"]
            counts["merged"] += 1
    for index, song in enumerate(songs):
        registry["songs"][song["id"]] = sorted(song_keys[index])
        registry["aliases"].pop(song["id"], None)  # an id back in use is no alias
    live = {s["id"] for s in songs}
    registry["live"] = sorted(live)
    counts["retired"] = sum(1 for sid in registry["songs"] if sid not in live and sid not in registry["aliases"])
    return registry, counts


def resolved_aliases(registry, live):
    """Old id → the id its song goes by now, through any chain of merges."""
    out = {}
    for old in registry["aliases"]:
        target, seen = registry["aliases"][old], {old}
        while target in registry["aliases"] and target not in seen:
            seen.add(target)
            target = registry["aliases"][target]
        if target in live and old not in live:
            out[old] = target
    return out


def cmd_check_ids():
    """Fixtures for the id registry, with invented songs."""
    failures = []
    def expect(ok, what):
        if not ok:
            failures.append(what)
            print("FAIL:", what)
    def song(title, **kw):
        return {"title": title, "charts": kw.pop("charts", []), **kw}
    first = [song("가나다 노래", charts=[{"src": "x", "post": 1}]),
             song("라마바 노래", hymn=12, books=[{"book": "h", "no": 12}]),
             song("사아자 노래", ccli=111)]
    registry = {"next": 1, "songs": {}, "aliases": {}}
    registry, _ = assign_ids(first, registry)
    ids = {s["title"]: s["id"] for s in first}
    expect(sorted(ids.values()) == ["c0001", "c0002", "c0003"], f"first ids: {ids}")
    # The same songs again: the same ids.
    again = [dict(s) for s in first]
    for s in again: s.pop("id")
    registry, counts = assign_ids(again, registry)
    expect({s["title"]: s["id"] for s in again} == ids and counts["new"] == 0, "a rebuild keeps every id")
    # A song added that sorts first: no id moves; it gets the next.
    added = [song("가가가 새 노래")] + [dict(s) for s in first]
    for s in added: s.pop("id", None)
    registry, counts = assign_ids(added, registry)
    expect(all(s["id"] == ids[s["title"]] for s in added[1:]), "an added song moves no one")
    expect(added[0]["id"] == "c0004", f"the new song gets the next id: {added[0]['id']}")
    # A title respelled, the post the same: the same song.
    renamed = [dict(s) for s in added]
    for s in renamed: s.pop("id")
    renamed[1]["title"] = "가나다노래 (다시)"
    registry, _ = assign_ids(renamed, registry)
    expect(renamed[1]["id"] == ids["가나다 노래"], "known by its post when its title changes")
    # Same title, another hymn: another song.
    other = [song("라마바 노래", hymn=99, books=[{"book": "h", "no": 99}])]
    registry2 = json.loads(json.dumps(registry))
    registry2, _ = assign_ids(other, registry2)
    expect(other[0]["id"] != ids["라마바 노래"], "another hymn number is another song")
    # Two songs merged into one: the old id becomes the kept one's alias.
    merged = [song("사아자 노래", ccli=111, charts=[{"src": "x", "post": 1}])]
    registry3 = json.loads(json.dumps(registry))
    registry3, counts = assign_ids(merged, registry3)
    aliases = resolved_aliases(registry3, {merged[0]["id"]})
    expect(counts["merged"] == 1 and set(aliases.values()) == {merged[0]["id"]},
           f"a merged song's id is an alias: {aliases}")
    # Nothing handed out twice.
    expect(registry3["next"] >= 5, "a retired id is not handed out again")
    # Seeding from a catalog keeps its ids.
    seeded = seed_registry({"songs": [{"id": "c0042", "title": "차카타 노래", "charts": []}]})
    fresh = [song("차카타 노래")]
    seeded, _ = assign_ids(fresh, seeded)
    expect(fresh[0]["id"] == "c0042" and seeded["next"] == 43, "a seeded catalog's ids stay")
    # The audit's cases (2026-11-20). Two songs of one medley post: one
    # missing for a build is no merge, and its id is not the other's.
    medley = [song("메들리 하나", charts=[{"src": "x", "post": 50}]), song("메들리 둘", charts=[{"src": "x", "post": 50}])]
    reg = {"next": 1, "songs": {}, "aliases": {}}
    reg, _ = assign_ids(medley, reg)
    one, two = medley[0]["id"], medley[1]["id"]
    alone = [song("메들리 하나", charts=[{"src": "x", "post": 50}])]
    reg, counts = assign_ids(alone, reg)
    expect(alone[0]["id"] == one and counts["merged"] == 0 and two not in reg["aliases"],
           f"a medley partner missing is no merge: {alone[0]['id']}, aliases {reg['aliases']}")
    # A new song sharing only a service video with a song that dropped out
    # does not take its id.
    reg = {"next": 1, "songs": {}, "aliases": {}}
    left = [song("떠난 노래", sung=[{"ch": "v1", "video": "VID"}]), song("남은 노래", sung=[{"ch": "v1", "video": "VID"}])]
    reg, _ = assign_ids(left, reg)
    gone_id = left[0]["id"]
    newcomer = [song("남은 노래", sung=[{"ch": "v1", "video": "VID"}]), song("새로 온 노래", sung=[{"ch": "v1", "video": "VID"}])]
    reg, _ = assign_ids(newcomer, reg)
    expect(newcomer[1]["id"] != gone_id, "a shared video hands no id to a newcomer")
    # A retired id is not revived by a title another song shares.
    reg = {"next": 1, "songs": {}, "aliases": {}}
    once = [song("같은 제목 노래", ccli=777)]
    reg, _ = assign_ids(once, reg)
    old_id = once[0]["id"]
    reg, _ = assign_ids([song("다른 곡")], reg)          # it drops out: retired
    stranger = [song("같은 제목 노래", ccli=888)]
    reg, _ = assign_ids(stranger, reg)
    expect(stranger[0]["id"] != old_id, "a retired id does not come back by title")
    titled = [song("같은 제목 노래")]
    reg, _ = assign_ids(titled, reg)
    expect(titled[0]["id"] != old_id, "nor by a title alone, with no number at all")
    # Another number in the same songbook is another song.
    reg = {"next": 1, "songs": {}, "aliases": {}}
    a = [song("책 노래", books=[{"book": "k", "no": 3}])]
    reg, _ = assign_ids(a, reg)
    b_ = [song("책 노래", books=[{"book": "k", "no": 3}]), song("책 노래 ", books=[{"book": "k", "no": 4}])]
    reg, _ = assign_ids(b_, reg)
    expect(b_[0]["id"] == a[0]["id"] and b_[1]["id"] != a[0]["id"], "another number in one songbook is another song")
    # Two songs of one title, no number, each on its own album: each keeps
    # its id, rebuild after rebuild (2026-11-28).
    def twins():
        return [song("Same Title", releases=[{"src": "x", "album": "First Album"}]),
                song("Same Title", releases=[{"src": "x", "album": "Second Album"}])]
    reg = {"next": 1, "songs": {}, "aliases": {}}
    t1 = twins(); reg, _ = assign_ids(t1, reg)
    t2 = twins()[::-1]; reg, counts = assign_ids(t2, reg)
    expect({s["releases"][0]["album"]: s["id"] for s in t1} == {s["releases"][0]["album"]: s["id"] for s in t2}
           and counts["new"] == 0, f"one title on two albums: ids stay ({counts})")
    # A retired twin holding the same number: the live id keeps it, and
    # the twin is its alias.
    reg = {"next": 1, "songs": {f"c{n:04d}": ["b:k:7", "t:책노래"] for n in range(1, 14)},
           "aliases": {}, "live": ["c0002"]}
    again = [song("책 노래", books=[{"book": "k", "no": 7}])]
    reg, counts = assign_ids(again, reg)
    expect(again[0]["id"] == "c0002" and reg["aliases"].get("c0001") == "c0002" and reg["aliases"].get("c0013") == "c0002",
           f"retired twins neither take the number nor are lost: {again[0]['id']}, {reg['aliases']}")
    # A song with no number joined into another: its id is an alias.
    reg = {"next": 1, "songs": {}, "aliases": {}}
    two = [song("새벽 별 노래", releases=[{"src": "x", "album": "Album"}]), song("새벽 별 노래하네")]
    reg, _ = assign_ids(two, reg)
    short_id = two[1]["id"]
    one = [song("새벽 별 노래", variants=["새벽 별 노래하네"], releases=[{"src": "x", "album": "Album"}])]
    reg, counts = assign_ids(one, reg)
    expect(one[0]["id"] == two[0]["id"] and reg["aliases"].get(short_id) == one[0]["id"],
           f"a joined song's id is an alias: {reg['aliases']}")
    # An old alias to a song another number in the same book calls apart
    # goes to the song that has its number.
    reg = {"next": 4, "songs": {"c0001": ["b:k:7", "t:책노래"], "c0002": ["b:k:9", "t:다른책노래"],
                                "c0003": ["b:k:7", "t:책노래"]},
           "aliases": {"c0001": "c0002"}, "live": ["c0002", "c0003"]}
    both = [song("다른 책 노래", books=[{"book": "k", "no": 9}]), song("책 노래", books=[{"book": "k", "no": 7}])]
    reg, _ = assign_ids(both, reg)
    expect(both[1]["id"] == "c0003" and reg["aliases"].get("c0001") == "c0003",
           f"an old wrong alias goes to its own song: {both[1]['id']}, {reg['aliases']}")

    # The team's 곡정보: a row saved under an id that has since merged
    # reaches the song it merged into, whatever the row's title says.
    import tempfile
    with tempfile.TemporaryDirectory() as tmp:
        with open(os.path.join(tmp, "info.json"), "w", encoding="utf-8") as f:
            json.dump([["옛제목", "c0007", "옛 제목", "G", "72", "감사", "x", "y"]], f, ensure_ascii=False)
        live = [{"id": "c0009", "title": "합쳐진 노래", "charts": []}]
        cfg = {"_root": tmp, "song_info": {"file": "info.json"}}
        applied = apply_song_info(cfg, live, [], {"c0007": "c0009"})
        expect(applied == 1 and live[0].get("originalKey") == "G" and live[0].get("tags") == ["감사"],
               f"a 곡정보 row follows its song through a merge: {live[0]}")
    if failures:
        sys.exit(f"{len(failures)} failure(s)")
    print("all catalog id checks passed")


# ---------------------------------------------------------------------------
# The channels' videos (user, 2026-11-26: the video index is part of what
# the catalog tracks, kept up the way the catalog is)
#
# Every upload of the app's worship channels is read to songs by the app's
# own code, against the catalog (Tools/build-video-index.swift), and kept
# beside the config: catalog/videos.json. Here it goes into the catalog —
# whole, as its last key, and each song it names gets the ids of its
# videos, newest first.
#
# Attached, never joined: a video's title names a song the catalog already
# has, or stands in the list as a song two channels sing. It makes no two
# songs one, so no id is lost to it (audit, 2026-11-25: read as mentions,
# the uploads joined 41 pairs of songs by their second titles and took 13
# ids with them).

VIDEOS_KEY = "videos"


def videos_path(config):
    return at(config, config.get("videos", "catalog/videos.json"))


def load_videos(config):
    path = videos_path(config)
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as f:
        section = json.load(f)
    if not isinstance(section, dict) or not isinstance(section.get("videos"), list) \
            or not isinstance(section.get("songs"), list):
        sys.exit(f"{path}: not the channels' videos")
    return section


def is_backing(row):
    return len(row) > 5 and row[5] == 1


def attach_videos(catalog, section):
    """Puts the videos into a catalog: the list as its last key (the app
    finds it from the end of the file, VideoIndex.section), and under each
    song the ids of its videos, newest first. A song row names its catalog
    song by id — through the aliases, for one that has merged since the
    videos were read. Returns what happened, for the review."""
    counts = Counter()
    for song in catalog["songs"]:
        song.pop(VIDEOS_KEY, None)
        for album in song.get("albums", []):
            album.pop("backing", None)
    catalog.pop(VIDEOS_KEY, None)
    if not section:
        return counts
    # An album whose track is a backing track — a team's MR album as a
    # playlist: the app plays a sung video of the song before it.
    backing = {row[0] for row in section["videos"] if is_backing(row)}
    for song in catalog["songs"]:
        for album in song.get("albums", []):
            if album.get("video") in backing:
                album["backing"] = True
    by_id = {song["id"]: song for song in catalog["songs"]}
    aliases = catalog.get("aliases", {})
    rows = section["videos"]
    of = defaultdict(list)
    for row in section["songs"]:
        counts["songs read"] += 1
        sid = row[6] if len(row) > 6 else ""
        if not sid:
            # Two channels sing it, or only a piece of its title is a song's.
            counts["songs not named as a catalog song"] += 1
            continue
        sid = sid if sid in by_id else aliases.get(sid, "")
        if sid not in by_id:
            counts["songs whose id is gone"] += 1
            continue
        for place in row[5]:
            if 0 <= place < len(rows) and place not in of[sid]:
                of[sid].append(place)
    for sid, places in of.items():
        # The sung ones, then the backing tracks (MR, 연주 — a row's sixth
        # field, said where the titles were read): what plays a song takes
        # its first video, and the newest of a song was often its MR
        # (user, 2026-11-29). Each newest first; within a day, as the ids
        # fall — as the list is.
        places.sort(key=lambda place: (not is_backing(rows[place]), rows[place][3], rows[place][0]), reverse=True)
        by_id[sid][VIDEOS_KEY] = [rows[place][0] for place in places]
        counts["songs with videos"] += 1
        counts["videos on songs"] += len(places)
    counts["videos"] = len(rows)
    catalog[VIDEOS_KEY] = section
    return counts


# ---------------------------------------------------------------------------
# Two songs of one title. Everything joins a video to a song by its title
# — the app on a device as much as this builder — so a team's own song
# had, among its versions, four videos of another writer's song of the
# same one word, from that writer's channel (user, 2026-11-30).
#
# Nothing in a title tells a namesake from a cover: 「가나다 노래 - 홍길동
# (원곡 김철수)」 is said of both. So it is judged, one title on one
# channel at a time, and kept beside the config (same-title-judged.jsonl:
# title, channel id, another true or false, why, when, by whom):
#   • judged another: the catalog's song says so (`apart`: the channel's
#     id), and a video of that title on that channel is read as no video
#     of it — where the channels' videos are read (build-video-index.swift)
#     and on a device (SongCatalog.isAnother);
#   • not yet judged: where a video's title names an original or a writer
#     the catalog does not know the song by, it is written out to be
#     judged (same-title-candidates.jsonl).
# The other song is not made a song here: the catalog knows one song by a
# title, and its videos stay videos.

TITLE_JUDGED = "catalog/same-title-judged.jsonl"
TITLE_ASK = "catalog/same-title-candidates.jsonl"
CLAIM_NAME = r"(?<![가-힣])[가-힣]{2,4}|[A-Za-zÀ-ÿ][A-Za-zÀ-ÿ. ]{2,24}?"
CLAIM_ORIGINAL = re.compile(r"원곡자?\s*[-:–]?\s*([^,()\[\]|/]{2,20})")
CLAIM_IS_ORIGINAL = re.compile(r"(" + CLAIM_NAME + r")\s*(?:목사님?|전도사|간사)?\s*\(\s*원곡자\s*\)")
CLAIM_BEFORE = re.compile(r"(" + CLAIM_NAME + r")\s*(?:목사님?|전도사|간사)?\s*[\(,]?\s*(?:작사|작곡)")
CLAIM_AFTER = re.compile(r"(?:작사|작곡)[가자]?\s*[:：/]?\s*(?:작곡[가자]?)?\s*[:：]?\s*"
                         r"([가-힣]{2,4}(?![가-힣])|[A-Za-zÀ-ÿ][A-Za-zÀ-ÿ. ]{2,24})")
NOT_A_CLAIM = re.compile(r"작사|작곡|편곡|프로젝트|미상|목사|허락|받|\.\.")


def origin_claims(title):
    """Who a video's title says the song is by or was first sung by:
    「(원곡- 김철수)」, 「홍길동(작사,작곡가)」, 「작사 작곡 Ann Lee」."""
    names = []
    for m in CLAIM_ORIGINAL.finditer(title):
        names += re.split(r"\s*-\s*", m.group(1))
    for pattern in (CLAIM_IS_ORIGINAL, CLAIM_BEFORE, CLAIM_AFTER):
        names += [m.group(1) for m in pattern.finditer(title)]
    out = []
    for name in names:
        name = tidy(re.sub(r"\d+\s*집$", "", tidy(name)))
        if len(norm(name)) >= 2 and not NOT_A_CLAIM.search(name) and name not in out:
            out.append(name)
    return out


def load_title_judged(config):
    path = at(config, config.get("same_titles", {}).get("judged", TITLE_JUDGED))
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def apply_apart(judged, songs, review):
    """Each title judged another song's on a channel, onto the one song
    the catalog has by that title. Returns how many."""
    by_title = defaultdict(dict)
    for song in songs:
        song.pop("apart", None)
        for name in [song["title"]] + song.get("variants", []):
            by_title[norm(name)][id(song)] = song
    applied = 0
    for record in judged:
        if not record.get("another"):
            continue
        hits = list(by_title.get(norm(record["title"]), {}).values())
        if len(hits) != 1:
            review.append(f"same title, judged another song on a channel, but {len(hits)} songs go by it: {record['title']}")
            continue
        apart = hits[0].setdefault("apart", [])
        if record["channel"] not in apart:
            apart.append(record["channel"])
            applied += 1
    return applied


def same_title_candidates(catalog, section, judged):
    """Videos whose title names an original or a writer the catalog does
    not know the song by — a namesake, or a cover: to be judged."""
    if not section:
        return []
    sources = {s["id"]: s.get("name", "") for s in catalog.get("sources", [])}
    by_id = {song["id"]: song for song in catalog["songs"]}
    aliases = catalog.get("aliases", {})
    settled = {(norm(r["title"]), r["channel"]) for r in judged}
    rows, channels = section["videos"], section["channels"]
    out, seen = [], set()
    for row in section["songs"]:
        sid = row[6] if len(row) > 6 else ""
        song = by_id.get(sid) or by_id.get(aliases.get(sid, ""))
        if not song:
            continue
        people = song.get("artists", []) + song.get("by", []) + song.get("translated", []) \
            + [song.get("knownBy") or "", (song.get("origin") or {}).get("artist") or ""] \
            + [sources.get(r.get("src"), "") for r in song.get("releases", [])] \
            + [sources.get(a.get("ch"), "") for a in song.get("albums", []) + song.get("sung", [])]
        people = {norm(p) for p in people if len(norm(p)) >= 2}
        if not people:
            continue   # nothing to compare a claim with
        names = {norm(n) for n in [song["title"]] + song.get("variants", [])}
        for place in row[5]:
            if not 0 <= place < len(rows):
                continue
            video = rows[place]
            channel = channels[video[2]]
            claims = origin_claims(video[1])
            if not claims or (song["id"], channel[0]) in seen or any((n, channel[0]) in settled for n in names):
                continue
            if any(c == p or c in p or p in c for c in map(norm, claims) for p in people):
                continue
            # On the channel of someone the song is known by, 「원곡 누구」
            # is who first sang their own song.
            if any(p in norm(channel[1]) or norm(channel[1]) in p for p in people):
                continue
            seen.add((song["id"], channel[0]))
            out.append({"title": song["title"], "song": song["id"], "channel": channel[0], "channelName": channel[1],
                        "video": video[1], "says": claims, "knownBy": sorted(people)[:8]})
    return out


def write_catalog(catalog, out_path):
    # Whole or not at all: the app bundles this file at its next build.
    with open(out_path + ".part", "w", encoding="utf-8") as f:
        json.dump(catalog, f, ensure_ascii=False, separators=(",", ":"))
    os.replace(out_path + ".part", out_path)


def default_out():
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "song-catalog.json")


def cmd_videos(config, out_path):
    """The videos last read, into the catalog as it stands — nothing else
    of it changes, and no id."""
    out_path = out_path or default_out()
    section = load_videos(config)
    if section is None:
        sys.exit(f"no videos at {videos_path(config)}: Tools/build-video-index.sh reads them")
    with open(out_path, encoding="utf-8") as f:
        catalog = json.load(f)
    counts = attach_videos(catalog, section)
    write_catalog(catalog, out_path)
    print(json.dumps({"out": os.path.abspath(out_path), "bytes": os.path.getsize(out_path), **counts},
                     ensure_ascii=False, indent=1))


def cmd_build(config, out_path):
    groups_sealed, _ = sealed(config)
    heads = load_heads(at(config, config["heads"]))
    earlier = load_heads(at(config, config.get("earlier_heads", ""))) if config.get("earlier_heads") else {}
    drafts = load_drafts(config)
    review = []
    mentions = []   # one per (source, page or post, song)

    # Artists: what follows 「_」 on a list, and what the config names.
    known_artists = {norm(a) for a in config.get("artists", [])}
    # A first pass over the lists for what follows 「_」: a team's name.
    for blog in config["blogs"]:
        for row in read_list(at(config, blog["list"])):
            for extra in re.split(r"\s*(?:│|\|)\s*|\s+악보", row["post_title"])[0].split("_")[1:]:
                extra = tidy(re.sub(KEY_RUN, " ", extra))
                if extra and hangul(extra) + latin(extra) >= 2 and not HYMN.search(extra) and not is_note(extra):
                    known_artists.add(norm(re.sub(r"\s*(?:버전|편곡|ver\.?)$", "", extra, flags=re.I)))

    # --- Blogs
    for blog in config["blogs"]:
        rows = read_list(at(config, blog["list"]))
        draft_by_post = defaultdict(list)
        for name, record in drafts.items():
            m = re.match(re.escape(blog["draft_prefix"]) + r"(\d+)-", name)
            if m:
                draft_by_post[m.group(1)].append(record)
        for row in rows:
            post = row["post_id"]
            m = re.search(r"/([A-G][b#]?)\s*코드", row.get("category", ""))
            category_key = m.group(1) if m else None
            parts = blog_title_parts(row["post_title"], category_key, known_artists)
            if not parts["songs"] and row.get("song_title") and not re.fullmatch(r"[0-9a-f]{16,}", row["song_title"]):
                parts["songs"] = [{"title": tidy(row["song_title"]), "alts": [], "english": [], "artists": []}]
            if not parts["songs"]:
                review.append(f"no title: {blog['id']} {post} {row['post_title']}")
                continue
            for a in parts["artists"]:
                known_artists.add(norm(a))
            head = None
            name = next((n for n in heads if n.startswith(f"{blog['head_prefix']}{post}-")), None)
            if name and row["song_group"] not in groups_sealed:
                head = read_head(heads[name])
            records = sorted(draft_by_post.get(post, []), key=lambda r: r["name"])
            key, key_from = draft_key(records) if records else (None, None)
            medley = len(parts["songs"]) > 1
            for song in parts["songs"]:
                title = song["title"]
                mention = {"src": blog["id"], "post": int(post), "group": row["song_group"], "title": title,
                           "alts": list(song["alts"]), "artists": list(song["artists"]) + list(parts["artists"]),
                           "hymn": parts["hymn"] if not medley else None,
                           "keys": [k for k, _ in parts["keys"]] if not medley else [],
                           "orig": [k for k, star in parts["keys"] if star] if not medley else [],
                           "english": list(song["english"]), "by": [], "translated": [], "scripture": [],
                           "medley": medley, "draft_key": None, "signature": None, "number": None}
                if head and head["title"] and not medley:
                    # 「1 가나다 노래」: a hymn's number printed before its title.
                    head_title = re.sub(r"^\s*\d{1,3}\s+(?=[가-힣])", "", head["title"])
                    if norm(head_title) == norm(title) or norm(head_title).startswith(norm(title)) and len(norm(title)) >= 4:
                        if spaced(head_title) and not spaced(title) and norm(head_title) == norm(title):
                            mention["title"] = head_title
                        mention["english"] += head["english"]
                        mention["by"] += head["by"]
                        mention["alts"] += [a for a in head["alts"] if norm(a) != norm(title)]
                        mention["scripture"] += head["scripture"]
                if records and not medley:
                    chords = [c["text"] for r in records for c in r.get("chords", [])]
                    mention["draft_key"] = key_name(key) if key else None
                    mention["signature"] = signature(chords, key) if key else None
                mentions.append(mention)

    # --- Songbooks
    for book in config["books"]:
        pattern = re.compile(book["file"])
        for name in sorted(os.listdir(at(config, book["pages"]))):
            m = pattern.match(name)
            if not m:
                continue
            stem = os.path.splitext(name)[0]
            lines = heads.get(book["head_prefix"] + stem) or earlier.get(book["earlier_prefix"] + stem)
            number = int(m.group(1)) if book.get("number_is_book_number") else None
            head = read_head(lines or [], number_title=book.get("number_is_book_number", False), number=number)
            if not head["title"]:
                review.append(f"no title: {book['id']} {stem}")
                continue
            if number and head["number"] and head["number"] != number:
                review.append(f"number differs: {book['id']} {stem} page says {head['number']}")
            record = drafts.get(book["draft_prefix"] + stem)
            key, key_from = draft_key([record]) if record else (None, None)
            chords = [c["text"] for c in record.get("chords", [])] if record else []
            mentions.append({"src": book["id"], "post": None, "group": None, "title": head["title"],
                             "alts": head["alts"], "artists": [], "hymn": None,
                             "keys": [key_name(key)] if key else [], "orig": [],
                             "english": head["english"], "by": head["by"], "translated": head["translated"],
                             "scripture": head["scripture"], "medley": False,
                             "draft_key": key_name(key) if key else None,
                             "signature": signature(chords, key) if key else None, "number": number,
                             "page": stem})

    # --- Songbooks known by their index alone: a number and a title for each
    # song, no pages (a published index of a songbook). Nothing but the title and where the
    # book numbers it; a title written solid gives way to a spaced one from
    # anywhere else.
    for index in config.get("indexes", []):
        path = at(config, index["file"])
        if not os.path.exists(path):
            review.append(f"no index file: {index['id']}")
            continue
        with open(path, encoding="utf-8") as f:
            records = [json.loads(line) for line in f if line.strip()]
        # A title the index wrote solid, spaced as a songbook prints it
        # (Tools/space-song-titles.py): the same letters, spaces put in.
        spacing = {}
        spacing_path = at(config, index["spacing"]) if index.get("spacing") else None
        if spacing_path and os.path.exists(spacing_path):
            with open(spacing_path, encoding="utf-8") as f:
                for line in f:
                    if line.strip():
                        pair = json.loads(line)
                        if pair["spaced"].replace(" ", "") == pair["solid"].replace(" ", ""):
                            spacing[pair["solid"]] = pair["spaced"]
        for record in records:
            record["title"] = spacing.get(record["title"].strip(), record["title"])
            record["alts"] = [spacing.get(a.strip(), a) for a in record.get("alts", [])]
        # Two numbers of one book are two songs, whatever their titles: a
        # title the book gives more than once — 「주님의 노래」 — names
        # none of them, so each goes by its first line, else stays alone.
        shared = Counter(norm(r["title"]) for r in records)
        for record in records:
            title = tidy(record["title"])
            # A second name as short as a title; a longer one is the song's
            # first line, and lyrics are not kept.
            alts = [tidy(a) for a in record.get("alts", []) if tidy(a) and len(norm(a)) <= 12]
            if shared[norm(title)] > 1:
                firsts = [a for a in alts if shared[norm(a)] <= 1 and norm(a) != norm(title)]
                title, alts = (firsts[0], []) if firsts else (f"{title} ({index['short']} {record['no']})", [])
            if hangul(title) + latin(title) < 2:
                continue
            # The key the book prints the song in, where its index says.
            printed = [record["key"]] if record.get("key") and parse_key(record["key"]) else []
            mentions.append({"src": index["id"], "post": None, "group": None, "title": title,
                             "alts": alts, "artists": [],
                             "hymn": None, "keys": printed, "orig": [], "english": [], "by": [], "translated": [],
                             "scripture": [], "medley": False, "draft_key": None, "signature": None,
                             "number": record["no"], "page": None, "index": True})

    # --- Worship channels: albums and collections (collect-album-tracks.swift)
    channels = {}
    albums_file = at(config, config["albums"]["file"]) if config.get("albums") else None
    if albums_file and os.path.exists(albums_file):
        with open(albums_file, encoding="utf-8") as f:
            records = [json.loads(line) for line in f if line.strip()]
        for record in records:
            channel = record["channelId"]
            if channel not in channels:
                channels[channel] = {"id": f"{config['albums'].get('prefix', 'v')}{len(channels) + 1}",
                                     "name": record["channel"]}
            known_artists.add(norm(record["channel"]))
        for record in records:
            mentions += album_mentions(record, channels[record["channelId"]], known_artists)
    # --- The channels' uploads (collect-album-tracks --uploads): each video
    # read as a one-track playlist of no album. A collection's song, so the
    # rule below keeps it only where it joins a song known otherwise or
    # more than one channel sang it — a video title misread stays out.
    uploads_file = at(config, config["albums"].get("uploads", "catalog/uploads.jsonl")) \
        if config.get("albums") else None
    if uploads_file and os.path.exists(uploads_file):
        seen_videos = {m.get("video") for m in mentions if m.get("video")}
        with open(uploads_file, encoding="utf-8") as f:
            uploads = [json.loads(line) for line in f if line.strip()]
        for upload in uploads:
            if not upload.get("songs") or upload.get("videoId") in seen_videos:
                continue
            # A Short — a hashtag for a title, a minute or two — is a clip of
            # a song, not a song sung: albums take 60 s, uploads two minutes.
            if upload["title"].lstrip().startswith("#") or (upload.get("seconds") or 0) < 120:
                continue
            seen_videos.add(upload["videoId"])
            if upload["channelId"] not in channels:
                channels[upload["channelId"]] = {"id": f"{config['albums'].get('prefix', 'v')}{len(channels) + 1}",
                                                 "name": upload["channel"]}
            known_artists.add(norm(upload["channel"]))
            record = {"kind": "uploads", "title": "", "channel": upload["channel"],
                      "playlistId": "uploads-" + upload["channelId"], "published": upload.get("published"),
                      "items": [{"title": upload["title"], "song": " + ".join(upload["songs"]),
                                 "seconds": upload.get("seconds"), "videoId": upload["videoId"],
                                 "published": upload.get("published"), "pos": None}]}
            mentions += album_mentions(record, channels[upload["channelId"]], known_artists)

    # Second titles that are teams: what a list put after 「_」, a config
    # name, or a team's word (워십, 교회, ver).
    for mention in mentions:
        keep = []
        for alt in mention["alts"]:
            if norm(alt) in known_artists or ARTIST_PATTERN.search(alt):
                if alt not in mention["artists"]:
                    mention["artists"].append(alt)
            elif latin(alt) >= 3 and not hangul(alt):
                mention["english"].append(alt)
            else:
                keep.append(alt)
        mention["alts"] = keep
    drop_channel_words(mentions, review)

    # --- Releases: the teams' discographies and the classics.
    release_list, release_sources = load_releases(config, review, known_artists)
    mentions += [m for m in release_list if not m.get("weak") and not m.get("canon")]
    weak_releases = [m for m in release_list if m.get("weak")]
    # The classics go by their English titles, which the Korean songs
    # learn only from the translations, below: joined after them.
    canon_releases = [m for m in release_list if m.get("canon")]

    book_srcs = {b["id"] for b in config["books"] + config.get("indexes", [])}

    # --- One song, many mentions: the same title, or one's second title
    # being another's title.
    union = Union()
    by_key = defaultdict(list)
    for i, mention in enumerate(mentions):
        union.find(i)
        by_key[norm(mention["title"])].append(i)
    merges = []
    for key, ids in by_key.items():
        for other in ids[1:]:
            # One book's two numbers under one title are two songs: the
            # second stays apart, and other books' same title goes with
            # the first.
            if two_numbers(union, mentions, ids[0], other, book_srcs):
                merges.append(f"same title, two numbers of one book: {mentions[other]['title']} "
                              f"({mentions[other]['src']} {mentions[other]['number']})")
                continue
            union.join(ids[0], other)
    # A 「second title」 that many songs carry is a note — 「가나버전」,
    # 「누구 인도」 — and joining by it chains hundreds of songs into one.
    carried = defaultdict(set)
    for mention in mentions:
        for alt in mention["alts"]:
            carried[norm(alt)].add(norm(mention["title"]))
    for mention in mentions:
        common = [a for a in mention["alts"] if len(carried[norm(a)]) >= 4]
        if common:
            review.append(f"note, not a title: {common[0]}")
            mention["alts"] = [a for a in mention["alts"] if a not in common]
    def one_claimant(alt):
        """Every title carrying this second title is one song's — the same,
        or one cut short of the other — not two songs sharing a phrase."""
        titles = sorted(carried[norm(alt)], key=len)
        return all(t.startswith(titles[0]) for t in titles)

    for i, mention in enumerate(mentions):
        for alt in mention["alts"]:
            k = norm(alt)
            if len(k) >= 3 and k in by_key and k != norm(mention["title"]) and one_claimant(alt):
                if two_numbers(union, mentions, i, by_key[k][0], book_srcs):
                    review.append(f"second title kept apart, two numbers of one book: {mention['title']} ({alt})")
                    continue
                union.join(i, by_key[k][0])
                merges.append(f"second title: {mention['title']} ({alt}) = {mentions[by_key[k][0]]['title']}")
    # One letter apart in a long title: a spelling (노래할찌라, 노래할지라).
    keys = sorted(by_key)
    for a_index, a in enumerate(keys):
        if len(a) < 7:
            continue
        for b in keys[a_index + 1:]:
            if len(b) < 7 or abs(len(a) - len(b)) > 1 or union.find(by_key[a][0]) == union.find(by_key[b][0]):
                continue
            if a[:2] != b[:2]:
                continue
            if edit_distance(a, b, 1) <= 1:
                left = [mentions[i] for i in by_key[a]]
                right = [mentions[i] for i in by_key[b]]
                witness = witnessed(left, right)
                said = f"{left[0]['title']} = {right[0]['title']}"
                if witness and not two_numbers(union, mentions, by_key[a][0], by_key[b][0], book_srcs):
                    union.join(by_key[a][0], by_key[b][0])
                    merges.append(f"one letter ({witness}): {said}")
                else:
                    merges.append(f"one letter, kept apart: {said}")

    # Close titles across the songbooks: joined on evidence or a kept
    # judgement; the rest written out to be judged.
    judged_path = at(config, config.get("same_songs", {}).get("judged", "catalog/same-song-judged.jsonl"))
    close_merges, to_judge = close_titles(mentions, union, book_srcs, load_same_judged(judged_path))
    merges += close_merges
    review.append(f"close titles: {len(close_merges)} joined, {len(to_judge)} to judge (Tools/judge-same-songs.py)")

    clusters = defaultdict(list)
    for i in range(len(mentions)):
        clusters[union.find(i)].append(i)
    # A song only one channel's catch-all collection has — no chart, no
    # album, no other team — is as likely a talk or a jam as a song.
    for root in list(clusters):
        group = [mentions[i] for i in clusters[root]]
        if all(m.get("collection") for m in group) and len({m["src"] for m in group}) == 1:
            review.append(f"collection only: {group[0]['title']}")
            del clusters[root]

    # --- The hymnal, then a publisher's translated songs.
    references = load_hymnal(config, review) + load_translations(config, review)
    attach_references(references, mentions, clusters, review, merges)
    left_tracks = attach_weak_releases(weak_releases, mentions, clusters, review)
    attach_canon(canon_releases, mentions, clusters, review, merges)
    song_merges, song_ask = close_songs(mentions, clusters, load_same_judged(judged_path))
    merges += song_merges
    attach_tracks_by_videos(left_tracks, mentions, clusters, load_videos(config), release_sources, review)
    ask_path = at(config, config.get("same_songs", {}).get("ask", "catalog/same-song-candidates.jsonl"))
    with open(ask_path + ".part", "w", encoding="utf-8") as f:
        for item in to_judge + song_ask:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")
    os.replace(ask_path + ".part", ask_path)
    review.append(f"close songs: {len(song_merges)} joined, {len(song_ask)} to judge (Tools/judge-same-songs.py)")
    reference_srcs = {m["src"] for m in references}
    hymnal_numbers = {m["hymn"]: m["title"] for m in references if m["hymn"]}

    # --- Songs
    names = {s["id"]: s for s in config["blogs"] + config["books"]}
    published = {b["id"]: b["published"] for b in config["books"] + config.get("indexes", []) if b.get("published")}
    songs = []
    for root, ids in clusters.items():
        group = [mentions[i] for i in ids]
        titles = Counter()
        for m in group:
            # A spaced title counts for more than one written solid.
            titles[m["title"]] += 3 if spaced(m["title"]) or len(norm(m["title"])) <= 3 else 1
            if m["src"] in [b["id"] for b in config["books"]]:
                titles[m["title"]] += 2
            elif m.get("reference") and m["hymn"]:
                titles[m["title"]] += 8  # the hymnal's own title
            elif m.get("video"):
                titles[m["title"]] += 1
        title = voted_title(titles)
        variants = []
        for m in group:
            for t in [m["title"]] + m["alts"]:
                if norm(t) != norm(title) and norm(t) not in [norm(v) for v in variants] and len(norm(t)) >= 2 \
                        and not HYMN.search(t):
                    variants.append(t)
        english = []
        for m in group:
            if m.get("reference"):
                continue
            for e in m["english"]:
                if norm(e) not in [norm(x) for x in english]:
                    english.append(e)
        english = [e for e in (clean_english(e, known_artists) for e in english) if e]
        # A reference's English title is the original's, as published.
        english = [e for m in group if m.get("reference") for e in m["english"]] + english
        english = [e for i, e in enumerate(english) if norm(e) not in [norm(x) for x in english[:i]]]
        by = [b for b in split_names([b for m in group for b in m["by"]]) if not re.fullmatch(r"[\d.\s]+|.*\d+집.*", b)]
        translated = []
        for m in group:
            for t in m["translated"]:
                if t not in translated:
                    translated.append(t)
        artists = []
        for m in group:
            for a in m["artists"]:
                if norm(a) not in [norm(x) for x in artists]:
                    artists.append(a)
        scripture = []
        for m in group:
            for s in m["scripture"]:
                if s not in scripture:
                    scripture.append(s)
        hymn = next((m["hymn"] for m in group if m.get("reference") and m["hymn"]), None)
        if hymn is None:
            hymn = next((m["hymn"] for m in group if m["hymn"]), None)
            if hymn and hymn in hymnal_numbers:
                # The hymnal gives this number to another hymn: the chart
                # counted by another edition. A hymn, number unknown.
                review.append(f"hymn number set aside: {group[0]['title']} said {hymn}, the hymnal's {hymn} is "
                              f"{hymnal_numbers[hymn]}")
                hymn = 0
        if hymn is None and any(m["hymn"] == 0 for m in group):
            hymn = 0
        key_counts = Counter()
        for m in group:
            for k in m["keys"]:
                parsed = parse_key(k)
                if parsed:
                    key_counts[key_name(parsed)] += 1
            if m["draft_key"] and not m["keys"]:
                key_counts[m["draft_key"]] += 1
        orig = Counter(key_name(parse_key(k)) for m in group for k in m["orig"] if parse_key(k))
        charts = []
        channel_ids = {c["id"] for c in channels.values()}
        for m in sorted(group, key=lambda m: (m["src"], m["post"] or 0, m.get("page") or "")):
            if m["src"] in channel_ids or m.get("reference") or m.get("index") or "release" in m:
                continue
            entry = {"src": m["src"]}
            if m["post"] is not None:
                entry["post"] = m["post"]
            if m["number"]:
                entry["no"] = m["number"]
            ks = m["keys"] or ([m["draft_key"]] if m["draft_key"] else [])
            if ks:
                entry["keys"] = [key_name(parse_key(k)) for k in ks if parse_key(k)]
            if m["orig"]:
                entry["orig"] = key_name(parse_key(m["orig"][0]))
            if m["medley"]:
                entry["medley"] = True
            charts.append(entry)
        signature_ = next((m["signature"] for m in group if m["signature"] and not m["medley"]), None)
        albums, sung = [], {}
        for m in sorted((m for m in group if m["src"] in channel_ids), key=lambda m: -(m["year"] or 0)):
            if m["album"] and m["playlist"] not in [a["list"] for a in albums]:
                album = {"ch": m["src"], "list": m["playlist"], "title": m["album"], "track": m["track"],
                         "video": m["video"]}
                if m["year"]:
                    album["year"] = m["year"]
                albums.append(album)
            if m["src"] not in sung:
                sung[m["src"]] = {"ch": m["src"], "video": m["video"], **({"year": m["year"]} if m["year"] else {})}
        song = {"title": title}
        if variants: song["variants"] = variants
        if english: song["english"] = english
        if by: song["by"] = by
        if translated: song["translated"] = translated
        if artists: song["artists"] = artists
        if hymn is not None: song["hymn"] = hymn
        if key_counts: song["keys"] = [k for k, _ in key_counts.most_common()]
        if orig: song["originalKey"] = orig.most_common(1)[0][0]
        books = [{"book": book, "no": no} for m in group for book, no in m.get("places", [])]
        books += [{"book": m["src"], "no": m["number"]} if m["number"] else {"book": m["src"]}
                  for m in group if m["src"] in [b["id"] for b in config["books"]] or m.get("index")]
        if books: song["books"] = books
        ccli = next((m["ccli"] for m in group if m.get("ccli")), None)
        if ccli: song["ccli"] = ccli
        themes = []
        for m in sorted(group, key=lambda m: not m["hymn"]):
            for t in m.get("themes", []):
                if t not in themes:
                    themes.append(t)
        if themes: song["themes"] = themes
        time_ = next((m["time"] for m in group if m.get("time")), None)
        if time_: song["time"] = time_
        credit = next((m["credit"] for m in group if m.get("credit")), None)
        if credit: song["credit"] = credit
        refs = [r for m in group for r in m.get("refs", [])]
        if refs: song["refs"] = refs
        if scripture: song["scripture"] = scripture
        song["charts"] = charts
        if signature_: song["harmony"] = signature_
        if albums: song["albums"] = albums
        if sung: song["sung"] = list(sung.values())
        releases, origin = release_facts(group)
        # A hymn, or a song translated from another language, came from
        # its hymnal or its original: a Korean team's recording of it is a
        # later one, whatever its year.
        # Writers all in Latin letters: a translation, whoever recorded it here.
        foreign = bool(by) and all(latin(b) >= 3 and not hangul(b) for b in by)
        if origin and not any(m.get("canon") for m in group) and \
                (hymn is not None or ccli or translated or foreign or any(m.get("reference") for m in group)):
            origin = None
        # A songbook printed in 2000 had the song by then: a release after
        # the earliest such book is a later recording, the first unknown.
        printed = [published[m["src"]] for m in group if m["src"] in published]
        if origin and printed and origin["year"] > min(printed):
            origin = None
        if releases:
            # The artist is the source's, said once there; a classic's
            # release carries its own.
            song["releases"] = [{k: v for k, v in r.items() if k not in ("artist", "_day")} for r in releases]
        if origin: song["origin"] = origin
        # Whose recording a translation is known by — not a hymn's, which
        # the publisher's new setting of it does not make one singer's.
        known = next((m["known_by"] for m in group if m.get("known_by")), None)
        if known and hymn is None: song["knownBy"] = known
        song["_ids"] = ids
        songs.append(song)

    for field in ("translated", "by", "artists"):
        fold_spellings(songs, field)
    for s in songs:
        if "by" in s:
            s["by"] = [b for b in s["by"] if len(norm(b)) >= 2 and not b.endswith("^")] or s.pop("by")
            if not s.get("by"):
                s.pop("by", None)
    respace(songs)
    for s in songs:
        s["translated"] = [re.sub(r"\s*번$", "", t) for t in s.get("translated", [])] or s.pop("translated", None) or []
        if not s["translated"]:
            del s["translated"]

    # Medleys: songs a post sang as one.
    song_of = {}
    for index, song in enumerate(songs):
        for i in song["_ids"]:
            song_of[i] = index
    medleys = defaultdict(set)
    by_post = defaultdict(list)
    for i, m in enumerate(mentions):
        if m["medley"] and i in song_of:
            # One post, one video, or one album track is one medley; a
            # mention with none of them names no medley — else every album
            # track of a team's medleys would be one.
            where = m["post"] or m.get("video") or m.get("medley_key")
            if where:
                by_post[(m["src"], where)].append(song_of[i])
    for parts in by_post.values():
        for a in parts:
            for b in parts:
                if a != b:
                    medleys[a].add(b)

    songs.sort(key=lambda s: (norm(s["title"]), s["title"]))
    # Ids that stay (catalog/ids.json), seeded from the catalog last built.
    out_path = out_path or default_out()
    ids_path = at(config, config.get("ids", "catalog/ids.json"))
    if os.path.exists(ids_path):
        registry = json.load(open(ids_path, encoding="utf-8"))
        if "live" not in registry and os.path.exists(out_path):
            # A registry from before "live" was kept: the catalog last built says.
            registry["live"] = sorted(s["id"] for s in json.load(open(out_path, encoding="utf-8")).get("songs", []))
    elif os.path.exists(out_path):
        registry = seed_registry(json.load(open(out_path, encoding="utf-8")))
        review.append(f"ids: registry seeded from {os.path.basename(out_path)}")
    else:
        registry = {"next": 1, "songs": {}, "aliases": {}}
    if os.path.exists(out_path):
        # What the catalog last built says of each id it handed out, read
        # again: a key kind added since (releases, 11-28) holds its id
        # from the first build that knows it.
        for old in json.load(open(out_path, encoding="utf-8")).get("songs", []):
            if old.get("id") in registry["songs"]:
                registry["songs"][old["id"]] = sorted(set(registry["songs"][old["id"]]) | id_keys(old))
    registry, id_counts = assign_ids(songs, registry)
    review.append("ids: " + ", ".join(f"{k} {v}" for k, v in sorted(id_counts.items())))
    old_index = {}
    # Map the clusters' indices before sorting to their new ids.
    for index, song in enumerate(songs):
        for i in song["_ids"]:
            old_index[song_of[i]] = song["id"]
    for index, song in enumerate(songs):
        old = song_of[song["_ids"][0]]
        if medleys.get(old):
            song["medley"] = sorted({old_index[o] for o in medleys[old]})
        del song["_ids"]

    # --- The team's 곡 정보, over everything collected.
    applied = apply_song_info(config, songs, review, resolved_aliases(registry, {s["id"] for s in songs}))
    if applied:
        review.append(f"song info applied: {applied}")
    apply_bible(config, songs, review, resolved_aliases(registry, {s["id"] for s in songs}))
    read_counts = apply_read_themes(config, songs, resolved_aliases(registry, {s["id"] for s in songs}))
    title_judged = load_title_judged(config)
    apart = apply_apart(title_judged, songs, review)
    review.append("themes read: " + (", ".join(f"{k} {v}" for k, v in sorted(read_counts.items())) or "none yet"))

    sources = []
    for blog in config["blogs"]:
        sources.append({"id": blog["id"], "kind": "blog", "name": blog["name"],
                        **({"postURL": blog["post_url"]} if blog.get("post_url") else {})})
    def scope(spec):
        """What a source is, for 「카탈로그에 담긴 것」: a list read from
        one place or several."""
        out = {k: spec[k] for k in ("publisher", "edition", "numbers", "count", "note") if spec.get(k)}
        if spec.get("from"):
            out["from"] = [spec["from"]] if isinstance(spec["from"], str) else list(spec["from"])
        return out
    for book in config["books"] + config.get("indexes", []):
        sources.append({"id": book["id"], "kind": "book", "name": book["name"], "short": book.get("short", book["name"]),
                        **({"year": book["year"]} if book.get("year") else {}),
                        **scope(book)})
    sources += release_sources

    for channel in channels.values():
        sources.append({"id": channel["id"], "kind": "channel", "name": channel["name"]})
    if config.get("hymnal"):
        spec = config["hymnal"]
        sources.append({"id": spec["id"], "kind": "hymnal", "name": spec["name"], "short": spec.get("short", spec["name"]),
                        **({"postURL": spec["post_url"]} if spec.get("post_url") else {}),
                        **({"year": spec["year"]} if spec.get("year") else {}),
                        **scope(spec)})
        if spec.get("unified"):
            older = spec["unified"]
            sources.append({"id": older["id"], "kind": "hymnal-old", "name": older["name"],
                            "short": older.get("short", older["name"])})
    if config.get("translations"):
        spec = config["translations"]
        sources.append({"id": spec.get("id", "pc"), "kind": "publisher", "name": spec.get("name", "publisher"),
                        "short": spec.get("short", spec.get("name", "publisher")),
                        **({"postURL": spec["post_url"]} if spec.get("post_url") else {})})

    aliases = resolved_aliases(registry, {s["id"] for s in songs})
    catalog = {"version": 1, "made": __import__("datetime").date.today().isoformat(),
               "sources": sources, "songs": [{k: s[k] for k in ["id"] + [k for k in s if k != "id"]} for s in songs]}
    if aliases:
        catalog["aliases"] = aliases
    # The channels' videos as last read — against the catalog before this
    # one, so a song new here has none until they are read again
    # (Tools/build-video-index.sh, which build-song-catalog.sh and the
    # agent run next). After the ids: a video is no evidence for one.
    video_counts = attach_videos(catalog, load_videos(config))
    if video_counts:
        review.append("videos: " + ", ".join(f"{k} {v}" for k, v in sorted(video_counts.items())))
    else:
        review.append(f"videos: none read yet ({videos_path(config)})")
    # Namesakes: what was judged, and what a video's title gives cause to ask.
    title_ask = same_title_candidates(catalog, catalog.get(VIDEOS_KEY), title_judged)
    ask_titles = at(config, config.get("same_titles", {}).get("ask", TITLE_ASK))
    with open(ask_titles + ".part", "w", encoding="utf-8") as f:
        for item in title_ask:
            f.write(json.dumps(item, ensure_ascii=False) + "\n")
    os.replace(ask_titles + ".part", ask_titles)
    review.append(f"same titles: {apart} titles judged another song's on a channel, {len(title_ask)} to judge "
                  f"({os.path.basename(ask_titles)}: a video names an original or a writer the song is not known by)")
    for item in title_ask:
        review.append(f"same title? {item['title']} — {item['channelName']}: {item['video']} (says {', '.join(item['says'])})")
    write_catalog(catalog, out_path)
    with open(ids_path + ".part", "w", encoding="utf-8") as f:
        json.dump(registry, f, ensure_ascii=False, separators=(",", ":"))
    os.replace(ids_path + ".part", ids_path)

    # --- Review, beside the config
    stats = Counter()
    for s in songs:
        stats["songs"] += 1
        for field in ("variants", "english", "by", "translated", "artists", "keys", "originalKey", "books",
                      "bible", "harmony", "medley", "albums", "sung", "ccli", "themes", "read", "refs"):
            if field in s:
                stats[field] += 1
        if "hymn" in s:
            stats["hymn"] += 1
        srcs = {c["src"] for c in s["charts"]}
        stats["charted" if srcs else "channels only"] += 1
        if not spaced(s["title"]) and len(norm(s["title"])) > 5:
            stats["unspaced long title"] += 1
    with open(os.path.join(config["_dir"], "review.txt"), "w", encoding="utf-8") as f:
        f.write(json.dumps(stats, ensure_ascii=False, indent=1) + "\n\n")
        f.write("\n".join(merges) + "\n\n" + "\n".join(review) + "\n")
    print(json.dumps({"out": os.path.abspath(out_path), "bytes": os.path.getsize(out_path), **stats},
                     ensure_ascii=False, indent=1))

def cmd_check_bible():
    """The passages' rules on invented lines and an invented index — each
    fails quietly: a passage under the wrong song, or none where there is
    one. Run by catalog-agent.sh before each build."""
    import tempfile
    failures = []

    def expect(ok, what):
        if not ok:
            failures.append(what)

    bible = Bible(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "bible-krv"))
    review = []
    read = lambda line: printed_passages(line, bible, review, "check")
    expect(read("(Ps 시 100:1)") == [("PSA", 100, "1")], "a short name beside an English one")
    expect(read("시편 Psalms 18 : 1~2") == [("PSA", 18, "1-2")], "a full name, spaced colon, tilde range")
    expect(read("(데살로니가후서 3:16)") == [("2TH", 3, "16")], "a long full name")
    expect(read("요일 1:5, 시 123:1") == [("1JN", 1, "5"), ("PSA", 123, "1")], "two books")
    expect(read("사 40:21, 27:31") == [("ISA", 40, "21"), ("ISA", 40, "27-31")], "a dash read as a colon")
    expect(read("사 55:67") == [("ISA", 55, "6-7")], "a dash lost")
    expect(read("고전 28:20") == [], "a chapter the book does not have")
    expect(read("아멘 3:4") == [], "a word, not a book")
    expect(read("#시8:02") == [("PSA", 8, "2")], "a leading zero")

    with tempfile.TemporaryDirectory() as root:
        # Answers per chapter, each with the text's references in that
        # chapter only; the hymnal's page names the writer in English.
        answers = [
            {"ref": "Genesis 3", "texts": [{"title": "Light Over All", "author": "Doe, Jane, 1800-1870",
                                             "refs": "Genesis 3:15", "link": "t/1", "hymnals": 40}]},
            {"ref": "Psalm 98", "texts": [{"title": "Light Over All", "author": "Doe, Jane, 1800-1870",
                                            "refs": "Psalm 98", "link": "t/1", "hymnals": 40},
                                           {"title": "Light Over All", "author": "Roe, Ann",
                                            "refs": "Psalm 98:1", "link": "t/2", "hymnals": 90}]},
            {"ref": "John 1", "texts": [{"title": "O Word of Grace and Truth", "author": "Doe, Jane, 1800-1870",
                                          "refs": "John 1:14", "link": "t/3", "hymnals": 5}]},
        ]
        every = {f"{bible.english_name(code)} {c}" for code, chapters in bible.verses.items() for c in chapters}
        with open(os.path.join(root, "index.jsonl"), "w") as f:
            for a in answers:
                f.write(json.dumps(a) + "\n")
            for ref in sorted(every - {a["ref"] for a in answers}):
                f.write(json.dumps({"ref": ref, "texts": []}) + "\n")
        with open(os.path.join(root, "hymnal.jsonl"), "w") as f:
            f.write(json.dumps({"id": 7, "people": ["Doe_Jane", "Smith_John"]}) + "\n")
        config = {"_dir": root, "_root": root, "scripture": {"file": "index.jsonl"}, "hymnal": {"file": "hymnal.jsonl"}}
        index, by_author = load_scripture_index(config, bible, review)
        expect(index[english_words("Light Over All")]["t/1"]["refs"] == "Genesis 3:15; Psalm 98",
               "a text's references from every answer")
        cited = cited_surnames(config)
        expect(cited.get(7) == {"doe", "smith"}, f"writers by their cited pages: {cited.get(7)}")
        hymn = {"title": "모두 위의 빛", "english": ["Light Over All"], "hymn": 7, "by": ["가나다"]}
        got = index_passages(hymn, index, by_author, bible, review, cited.get(7))
        expect(got and got[0] == ("PSA", 98, None), f"the writer's text, its whole psalm first: {got}")
        expect(index_passages(dict(hymn, hymn=None), index, by_author, bible, review) == [],
               "two texts of the title, no writer known: none")
        near = {"title": "은혜와 진리", "english": ["O Word of Grace & Truth"], "hymn": 7}
        expect(index_passages(near, index, by_author, bible, review, cited.get(7)) == [("JHN", 1, "14")],
               "a near title of the writer's")
        partial = dict(config, scripture={"file": "partial.jsonl"})
        with open(os.path.join(root, "partial.jsonl"), "w") as f:
            f.write(json.dumps(answers[0]) + "\n")
        expect(not load_scripture_index(partial, bible, [])[0], "an index not finished is not used")

    if failures:
        print("\n".join("FAIL: " + f for f in failures))
        sys.exit(1)
    print("all bible checks passed")


def cmd_check_releases():
    """An album's tracks read as songs, and a song's origin. Made-up titles."""
    failures = 0
    def expect(ok, what):
        nonlocal failures
        print(("ok   " if ok else "FAIL ") + what)
        failures += 0 if ok else 1
    expect(release_parts("새벽의 노래 (Live)") == ["새벽의 노래"], "「(Live)」 is not the title")
    expect(release_parts("새벽의 노래 (feat. 홍길동)") == ["새벽의 노래"], "nor 「(feat. …)」")
    expect(release_parts("새벽의 노래 (MR)") == [] and release_parts("새벽의 노래 (Inst.)") == [], "an MR is no song")
    expect(release_parts("새벽의 노래 + 은혜의 강") == ["새벽의 노래", "은혜의 강"], "「A + B」 is a medley of two")
    expect(release_parts("새벽의 노래 & 은혜의 강") == ["새벽의 노래", "은혜의 강"], "…and so is 「A & B」")
    two = release_mentions({"album": "넷째", "collectionId": 9, "tracks": [{"no": 1, "title": "가나 + 다라"}, {"no": 2, "title": "마바 + 사아"}]},
                           "d1", "가나워십")
    expect(len({m["medley_key"] for m in two}) == 2, "two medley tracks of one album are two medleys, not one")
    sung_by = release_mentions({"album": "다섯째", "tracks": [{"no": 2, "title": "Hong Gil Dong (feat. 홍길동)"}]}, "d1", "가나워십")
    expect(all(m.get("weak") for m in sung_by), "a track named only by its singer, Korean only in 「(feat. …)」, makes no song")
    expect(release_parts("은혜의 강 (2015 Ver.)") == ["은혜의 강"], "a version is the same song")
    record = {"album": "첫 앨범", "released": "2012-03-01", "officialDate": "2004-05-01", "kind": "album",
              "tracks": [{"no": 1, "title": "새벽의 노래 (Morning Song)"}, {"no": 2, "title": "은혜의 강", "mr": True}]}
    ms = release_mentions(record, "d1", "가나워십")
    expect(len(ms) == 1 and ms[0]["title"] == "새벽의 노래" and ms[0]["english"] == ["Morning Song"],
           f"a track's English title in brackets is its English name — {[(m['title'], m['english']) for m in ms]}")
    expect(ms[0]["release"]["year"] == 2004, "the team's own date wins over the store's re-release date")
    best = release_mentions({"album": "가나워십 BEST", "released": "2001-01-01", "tracks": [{"no": 3, "title": "새벽의 노래"}]},
                            "d1", "가나워십")
    releases, origin = release_facts(ms + best)
    expect(origin == {"year": 2004, "album": "첫 앨범"}, f"a compilation is never the origin, though older — {origin}")
    expect([r["year"] for r in releases] == [2001, 2004], "releases oldest first")
    expect(best[0]["collection"], "a best-of is a collection: alone, it does not make a song")
    hymns = release_mentions({"album": "찬송가 모음 첫 번째", "released": "1999-01-01", "tracks": [{"no": 1, "title": "새벽의 노래"}]},
                             "d1", "가나워십")
    expect(release_facts(ms + hymns)[1]["year"] == 2004, "an album of hymns, though older, is not where a song came from")
    versions = release_mentions({"album": "어쿠스틱", "released": "2012-01-01", "tracks": [
        {"no": 1, "title": '"Morning Song 새벽의 노래 - Acoustic"'}, {"no": 2, "title": '"Morning Song - Acoustic" (Eng Ver.)'},
        {"no": 3, "title": "저녁 강 - 물가에서"}]}, "d1", "가나워십")
    expect([(m["title"], m["english"], bool(m.get("weak"))) for m in versions]
           == [("새벽의 노래", ["Morning Song"], False), ("Morning Song", ["Morning Song"], True), ("저녁 강 - 물가에서", [], False)],
           f"a version in quotes and after a dash is its song, in either language; a dash before other words is the title's — "
           f"{[(m['title'], m['english']) for m in versions]}")
    june = release_mentions({"album": "어쿠스틱 세션", "released": "2012-06-22", "tracks": [{"no": 1, "title": "저녁 강"}]}, "d1", "가나워십")
    april = release_mentions({"album": "저녁 강 - Single", "released": "2012-04-07", "kind": "single",
                              "tracks": [{"no": 1, "title": "저녁 강"}]}, "d1", "가나워십")
    releases, origin = release_facts(june + april)
    expect(origin == {"year": 2012, "album": "저녁 강 - Single"} and all("_day" not in r for r in releases),
           f"two releases of one year: the earlier day is where the song came from — {origin}")
    english = release_mentions({"album": "둘째", "released": "2010-01-01", "tracks": [{"no": 1, "title": "Morning Song"}]},
                               "d1", "가나워십")
    expect(english and english[0].get("weak"), "a Korean team's English-titled track makes no song of its own")
    clusters = {0: [0]}
    pool = list(ms)
    attach_weak_releases(english, pool, clusters, [])
    expect(len(clusters[0]) == 2, "…but joins the song already known by that English title")
    stray = release_mentions({"album": "셋째", "released": "2011-01-01", "tracks": [{"no": 1, "title": "Unknown Light"}]}, "d1", "가나워십")
    attach_weak_releases(stray, pool, clusters, [])
    expect(len(clusters[0]) == 2 and len(pool) == 2, "…and is left out when no song is")
    # Whose song an English name is (2026-11-30): another team's video
    # alone does not say a team's track is the song it names so.
    def named(by=(), hymn=None, video="vid1", artists=("다라워십",)):
        return {"src": "v1", "title": "은혜의 강", "alts": [], "english": ["River"] if video else [], "by": list(by), "hymn": hymn,
                "artists": list(artists), **({"video": video} if video else {})}
    def joins(song, team="가나워십", names=None, extra=()):
        track = release_mentions({"album": "강", "released": "2005-01-01", "tracks": [{"no": 1, "title": "River Song"}]}, "d1", team)
        for m in track:
            m["team"] = names or [team]
        song = dict(song, english=["River Song"] if song["english"] else [])
        pool, clusters = [song] + list(extra), {0: list(range(1 + len(extra)))}
        left = attach_weak_releases(track, pool, clusters, [])
        return not left
    expect(not joins(named()), "a name only another team's video gives a song joins no track of this team's")
    expect(joins(named(artists=["GANA WORSHIP"]), names=["가나워십", "Gana Worship"]),
           "…but joins the team's own, the channel under another of its names")
    expect(joins(named(by=["Jane Doe"])) and joins(named(hymn=12)),
           "…and a translated song's — foreign writers', a hymn's: the name it came by")
    expect(joins(named(by=["가나워십"])), "…and a song the team wrote")
    expect(joins(named(), extra=[dict(named(video=None), english=["River Song"])]),
           "a name a chart prints for the song joins as before")
    # The classics: made-up titles, writers and albums.
    def classic(title, by=(), year=1990):
        return {"src": "cl", "title": title, "english": [title], "by": list(by), "canon": True, "alts": [],
                "release": {"src": "cl", "album": "Praise One", "artist": "The Singers", "kind": "album", "year": year}}
    korean = {"src": "bb", "title": "새벽의 노래", "english": ["Morning Song"], "by": ["Ann Lee"], "alts": [],
              "release": {"src": "d1", "album": "첫 앨범", "kind": "album", "year": 1985}}
    pool, clusters = [korean], {0: [0]}
    attach_canon([classic("Morning Song", by=["Ann Lee"])], pool, clusters, [], [])
    expect(len(clusters[0]) == 2, "a classic joins the Korean song known by its English title")
    expect(release_facts([pool[i] for i in clusters[0]])[1] == {"year": 1990, "album": "Praise One", "artist": "The Singers"},
           "…and its own recording is the origin, not the team's earlier-dated album")
    attach_canon([classic("Morning Song", by=["Bo Park"])], pool, clusters, [], [])
    expect(len(clusters[0]) == 2 and len(clusters) == 2, "another song of that name, by other writers, stays apart")
    attach_canon([classic("Evening Light")], pool, clusters, [], [])
    expect(len(clusters) == 3, "a classic no Korean song names is a song of its own")
    print("\nall passed" if not failures else f"\n{failures} FAILED")
    sys.exit(1 if failures else 0)


def cmd_check_joins():
    """Close titles across songbooks: joined only on evidence or a kept
    judgement, never into two numbers of one book. Made-up titles."""
    failures = 0
    def expect(ok, what):
        nonlocal failures
        print(("ok   " if ok else "FAIL ") + what)
        failures += 0 if ok else 1
    def mention(src, no, title, by=(), english=()):
        return {"src": src, "number": no, "title": title, "alts": [], "by": list(by), "english": list(english),
                "group": None, "keys": []}
    books = {"ba", "bb"}
    def run(ms, judged=None):
        union = Union()
        for i in range(len(ms)):
            union.find(i)
        merges, ask = close_titles(ms, union, books, judged or {})
        return union, merges, ask

    ms = [mention("ba", 1, "새벽 새벽 새벽"), mention("bb", 5, "새벽 새벽 새벽하신 주")]
    union, merges, ask = run(ms)
    expect(union.find(0) != union.find(1) and len(ask) == 1, "a title that starts another is asked about, not joined")
    pair = tuple(sorted(ask[0]["pair"]))
    union, merges, ask = run(ms, {pair: "different"})
    expect(union.find(0) != union.find(1) and not ask, "judged different: kept apart, not asked again")
    union, merges, ask = run(ms, {pair: "same"})
    expect(union.find(0) == union.find(1), "judged same: one song")
    ms = [mention("ba", 7, "은혜의 강가로", by=["홍길동"]), mention("bb", 9, "은혜의 강가로 나아가", by=["홍길동"])]
    union, merges, ask = run(ms)
    expect(union.find(0) == union.find(1) and not ask, "the same composer joins them without asking")
    ms = [mention("ba", 1, "새벽 새벽 새벽"), mention("ba", 2, "새벽 새벽 새벽하신 주")]
    union, merges, ask = run(ms, {tuple(sorted(("새벽새벽새벽", "새벽새벽새벽하신주"))): "same"})
    expect(union.find(0) != union.find(1), "never two numbers of one book in one song, judged or not")
    # The whole song is checked, not the title alone: 「가」 is already one
    # song with book ba's 3; 「가나다라」 is ba's 4.
    ms = [mention("ba", 3, "주의 날개 아래"), mention("bb", 8, "주의 날개 아래서"), mention("ba", 4, "주의 날개 아래서 쉬리")]
    union = Union()
    for i in range(3):
        union.find(i)
    union.join(0, 1)
    expect(two_numbers(union, ms, 1, 2, books), "a song joined so far brings its numbers along")

    # close_songs: whole songs, once the hymnal and the tracks are in
    # (2026-11-28). Made-up titles.
    def song_mention(title, src="d1", **kw):
        m = {"src": src, "number": None, "title": title, "alts": [], "by": [], "english": [], "group": None,
             "keys": [], "artists": [], "medley": False, "hymn": None, "reference": False, "places": []}
        m.update(kw)
        return m
    def songs_run(ms, judged=None):
        clusters = {i: [i] for i in range(len(ms))}
        merges, ask = close_songs(ms, clusters, judged or {})
        return clusters, ask
    hymn = song_mention("새벽 별 노래하네", src="hy", reference=True, hymn=12, places=[("hy", 12)])
    ms = [song_mention("새벽 별 노래"), hymn]
    clusters, ask = songs_run(ms)
    expect(len(clusters) == 2 and len(ask) == 1, "a track's short title of a hymn is asked about")
    clusters, ask = songs_run(ms, {tuple(sorted(("새벽별노래", "새벽별노래하네"))): "same"})
    expect(len(clusters) == 1, "judged same: the track joins the hymn")
    ms = [song_mention("새벽 별 노래", src="hy", reference=True, hymn=3, places=[("hy", 3)]), hymn]
    clusters, ask = songs_run(ms, {tuple(sorted(("새벽별노래", "새벽별노래하네"))): "same"})
    expect(len(clusters) == 2, "never two hymns in one song, judged or not")
    ms = [song_mention("저녁 강가에", english=["River at Evening"]),
          song_mention("저녁 강가에서 & 새벽 별 노래", english=["River at Evening"], medley=True)]
    clusters, ask = songs_run(ms)
    expect(len(clusters) == 2 and not ask, "a medley is no evidence and no title to be close to")
    ms = [song_mention("저녁 강가에", english=["Hallelujah!"]), song_mention("저녁 강가에서", english=["Hallelujah!"])]
    clusters, ask = songs_run(ms)
    expect(len(clusters) == 2, "a one-word English title is no evidence")
    ms = [song_mention("저녁 강가에"), song_mention("저녁 강가에", src="d2"), song_mention("저녁 강가에서")]
    clusters, ask = songs_run(ms, {tuple(sorted(("저녁강가에", "저녁강가에서"))): "same"})
    expect(len(clusters) == 3, "a judgement does not speak for a title two songs have")

    # A publisher's translated songs: what their titles are read as, and
    # what a song is called when another has its title (2026-11-29: a
    # flow of songs named 「…_편곡관리」 and 「… (Abc (Def))」). Made up.
    expect(translation_names(["새벽 별 노래_편곡관리"]) == ("새벽 별 노래", [], []),
           "the publisher's filing note is no part of a title")
    expect(translation_names(["저녁 강 (물가의 노래) (Simplified)"]) == ("저녁 강", [], ["물가의 노래"]),
           "a second Korean title in brackets; the simplified chart is the same song")
    expect(translation_names(["저녁 강 (물가의 노래) River Song (At Evening))"])
           == ("저녁 강", ["River Song (At Evening)"], ["물가의 노래"]),
           "a bracket left out before the English title is put back")
    listed = [{"title": "River Song", "by": "Some Singer / Some Conference"}, {"title": "River Song", "by": "Jane Doe"},
              {"title": "River Song (Choral Anthem SATB)", "by": "Word Music Choral / Orch. John Roe"}]
    expect(known_by(listed, ["John Roe"]) == "Some Singer" and known_by(listed, ["Jane Doe", "John Roe"]) == "Jane Doe",
           "known by the first recording listed, or the writer's own where the writer sings it")
    expect(known_by(listed[2:] + [{"title": "River Song", "by": "Chords\n   and the rest of a page"}], []) is None
           and known_by([], []) is None, "a choir setting or a page read past its end names nobody")
    expect(voted_title({"River Song At Evening": 3, "저녁 강": 3}) == "저녁 강"
           and voted_title({"River Song": 9, "저녁 강": 1, "저녁 강가": 3}) == "저녁 강가"
           and voted_title({"River Song": 6, "River song": 3}) == "River Song",
           "a song some source titles in Korean goes by its Korean title, however many call it in English; one none does keeps its English")

    # A team's English-titled track and the song its own video names
    # beside that title (2026-11-29). Made up.
    expect(latin_runs("저녁 강 River Song | Some Camp 2024 (Official Video)") == ["River Song", "Some Camp 2024"]
           and latin_runs("[At The Shore] 저녁 강 River Song Live") == ["At The Shore", "River Song"],
           f"the English names in a video's title — {latin_runs('저녁 강 River Song | Some Camp 2024 (Official Video)')}")
    expect(names_one_song("저녁 강 / River Song - 가나워십") and names_one_song("저녁 강 River Song | 가나워십 / 2024")
           and not names_one_song("새벽 별 / 저녁 강 Morning Star / River Song - 가나워십")
           and not names_one_song("01 Overture / 02 저녁 강 | 가나워십") and not names_one_song("저녁 강 + 새벽 별"),
           "a slash between a song's two names is one song; between two songs, or two numbered tracks, it is a medley")
    def track(title, src="d1"):
        return release_mentions({"album": title + " - Single", "released": "2024-01-01", "kind": "single",
                                 "tracks": [{"no": 1, "title": title}]}, src, "가나워십")
    def by_videos(tracks, channel="가나워십 GANA WORSHIP"):
        ms = [song_mention("저녁 강"), song_mention("새벽 별 노래"), song_mention("물가의 노래", src="d2")]
        clusters = {0: [0], 1: [1], 2: [2]}
        section = {"channels": [["UC1", channel], ["UC2", "다른 팀"]],
                   "videos": [["v1", "저녁 강 River Song | 가나워십", 0, "2024-02-01", 300],
                              ["v2", "새벽 별 노래 Morning Star (Live)", 0, "2024-03-01", 300],
                              ["v3", "물가의 노래 Morning Star", 0, "2024-04-01", 300],
                              ["v4", "물가의 노래 By The Water", 1, "2024-05-01", 300],
                              ["v5", "저녁 강 + Shore Song", 0, "2024-06-01", 300]],
                   "songs": [["저녁강", "저녁 강", 0, "", [], [0, 4], ""], ["새벽별노래", "새벽 별 노래", 0, "", [], [1], ""],
                             ["물가의노래", "물가의 노래", 0, "", [], [2, 3], ""]]}
        sources = [{"id": "d1", "kind": "discography", "name": "가나워십"}, {"id": "d2", "kind": "discography", "name": "라마 팀"}]
        still = attach_tracks_by_videos(tracks, ms, clusters, section, sources, [])
        return clusters, still, ms
    clusters, still, ms = by_videos(track("River Song"))
    expect(len(clusters[0]) == 2 and not still and ms[-1]["english"] == ["River Song"],
           "a track joins the song its team's video names beside that title, and is its English name")
    clusters, still, ms = by_videos(track("Morning Star"))
    expect(len(still) == 1 and all(len(ids) == 1 for ids in clusters.values()),
           "a title the team's videos put beside two songs joins neither")
    clusters, still, ms = by_videos(track("By The Water"))
    expect(len(still) == 1, "another team's video is no word of this team's track")
    clusters, still, ms = by_videos(track("Shore Song"))
    expect(len(still) == 1, "a medley's second title is not the first song's English name")
    clusters, still, ms = by_videos(track("River Song"), channel="딴 이름")
    expect(len(still) == 1, "a team with no channel read joins nothing")
    def reference(title, alts=(), english=()):
        return reference_mention("pc", title, alts=list(alts), english=list(english), by=["Jane Doe"])
    def attached(ref):
        ms = [song_mention("새벽 별 노래하네", english=["Morning Star"], by=["홍길동"], scripture=[], orig=[]),
              song_mention("물가의 노래", by=["홍길동"], scripture=[], orig=[])]
        clusters = {0: [0], 1: [1]}
        attach_references([ref], ms, clusters, [], [])
        return ref, clusters
    ref, clusters = attached(reference("저녁 강", alts=["새벽 별 노래하네"], english=["River Song (At Evening)"]))
    expect(len(clusters) == 3 and ref["title"] == "저녁 강" and ref["alts"] == [],
           "a title nothing else has stands as it is; a second title that is another song's is left off")
    ref, clusters = attached(reference("새벽 별 노래하네", alts=["새 후렴"], english=["River Song (At Evening)"]))
    expect(len(clusters) == 3 and ref["title"] == "새벽 별 노래하네 (River Song (At Evening))"
           and ref["alts"] == ["새벽 별 노래하네", "새 후렴"],
           "another song's title: the original's name goes beside it, and the title stays a name of it")

    # A channel's word beside its songs is no song's English name, and a
    # song so misnamed is not kept from its translation (2026-11-30: a
    # team's album on one half of a song, its videos on the other). Made up.
    def upload(video, title, song, channel="UC1"):
        record = {"kind": "uploads", "title": "", "channel": "가나워십", "playlistId": "uploads-" + channel, "published": "2024-01-01",
                  "items": [{"title": title, "song": song, "seconds": 300, "videoId": video, "published": "2024-01-01", "pos": None}]}
        return album_mentions(record, {"id": "v1", "name": "가나워십"}, {norm("가나워십")})
    lessons = upload("a", "저녁 강 | PLAY ALONG | 건반 | 가나워십 캠프 | River Song", "저녁 강") \
        + upload("b", "새벽 별 노래 | PLAY ALONG | 건반", "새벽 별 노래") + upload("c", "물가의 노래 | PLAY ALONG", "물가의 노래") \
        + upload("d", "들판에 서서 | Standing Field | 가나워십", "들판에 서서")
    expect([m["english"] for m in lessons] == [["PLAY ALONG"], ["PLAY ALONG"], ["PLAY ALONG"], ["Standing Field"]],
           f"read alone, each upload takes the piece after its song for the English name — {[m['english'] for m in lessons]}")
    words = drop_channel_words(lessons, [])
    expect(list(words) == [("v1", "playalong")] and [m["english"] for m in lessons] == [[], [], [], ["Standing Field"]],
           f"a piece beside three of a channel's songs is the channel's word, not a name; one beside one song stays — {[m['english'] for m in lessons]}")
    expect(upload("e", "저녁 강 | HOW TO PLAY | 건반", "저녁 강")[0]["english"] == []
           and upload("f", "저녁 강 | E.Guitar", "저녁 강")[0]["english"] == []
           and upload("g", "저녁 강 | Song Story", "저녁 강")[0]["english"] == [],
           "a lesson, an instrument's part and a talk about the song name nothing")
    def translated(song):
        ref = reference_mention("pc", "저녁 강", alts=[], english=["River Song"], by=["Jane Doe"])
        ms, clusters = [song], {0: [0]}
        attach_references([ref], ms, clusters, [], [])
        return ref, clusters
    ref, clusters = translated(dict(lessons[0], by=[], scripture=[], orig=[], english=["PLAY ALONG"]))
    expect(len(clusters) == 2 and ref["title"] == "저녁 강 (River Song)",
           "(a wrong English name keeps the song's own translation apart: why the word must go)")
    ref, clusters = translated(dict(lessons[0], by=[], scripture=[], orig=[]))
    expect(len(clusters) == 1 and len(clusters[0]) == 2, "with the word gone, the translation is the song")
    print("\nall passed" if not failures else f"\n{failures} FAILED")
    sys.exit(1 if failures else 0)


def cmd_check_videos():
    """The videos' way into a catalog, on invented songs. Each fails
    quietly: a song with another's videos, or with none; a list the app
    cannot find; a build that leaves last week's videos beside this
    week's."""
    failures = []
    def expect(ok, what):
        if not ok:
            failures.append(what)
            print("FAIL:", what)
    def catalog():
        return {"version": 1, "made": "2026-01-01", "sources": [],
                "songs": [{"id": "c0001", "title": "가나다 노래", "charts": []},
                          {"id": "c0002", "title": "라마바 노래", "charts": [], "videos": ["old"],
                           "albums": [{"ch": "v1", "list": "P1", "title": "MR 모음", "video": "v7", "backing": True},
                                      {"ch": "v1", "list": "P2", "title": "1집", "video": "v1", "backing": True}]},
                          {"id": "c0003", "title": "사아자 노래", "charts": []}],
                "aliases": {"c0009": "c0003"}}
    section = {"version": 1, "made": "2026-01-02", "channels": [["UC1", "하나"], ["UC2", "둘"]],
               "videos": [["v1", "가나다 노래", 0, "2026-01-01", 240, 0], ["v2", "가나다 노래 (Live)", 1, "2026-03-01", 300],
                          ["v3", "차카타", 0, "2025-01-01", 200], ["v4", "차카타", 1, "2025-02-01", 200],
                          ["v5", "사아자 노래", 0, "2024-05-05", 250], ["v6", "Ga Na Da", 1, "2026-03-01", 260],
                          ["v7", "가나다 노래 (MR)", 0, "2026-06-01", 240, 1]],
               "songs": [["가나다노래", "가나다 노래", 0, "", [], [0, 1, 6], "c0001"],
                         ["ganada", "Ga Na Da", 0, "", [], [5, 0], "c0001"],
                         ["차카타", "차카타", 0, "", [], [3, 2], ""],
                         ["사아자노래", "사아자 노래", 0, "", [], [4], "c0009"],
                         ["없는노래", "없는 노래", 0, "", [], [2], "c0777"],
                         ["옛줄", "옛 줄", 0, "", [], [9]]]}
    made = catalog()
    counts = attach_videos(made, section)
    songs = {s["id"]: s for s in made["songs"]}
    expect(list(made)[-1] == VIDEOS_KEY and made[VIDEOS_KEY] is section, f"the list is the catalog's last key: {list(made)}")
    expect(songs["c0001"].get("videos") == ["v6", "v2", "v1", "v7"],
           f"a song's videos from every row that names it, each once, newest first — its MR last, though the newest: "
           f"{songs['c0001'].get('videos')}")
    expect("videos" not in songs["c0002"], "a song no row names keeps no videos from the build before")
    expect([a.get("backing") for a in songs["c0002"]["albums"]] == [True, None],
           f"an album's track that is a backing track is marked, and a mark from the build before is not kept: {songs['c0002']['albums']}")
    expect(songs["c0003"].get("videos") == ["v5"], f"an id that merged since is followed: {songs['c0003'].get('videos')}")
    expect(counts["songs not named as a catalog song"] == 2 and counts["songs whose id is gone"] == 1,
           f"a row with no song, and one whose song is gone, are counted and attach nothing: {dict(counts)}")
    expect([s["id"] for s in made["songs"]] == ["c0001", "c0002", "c0003"] and made["aliases"] == {"c0009": "c0003"},
           "no song is added, joined or renamed by a video")
    text = json.dumps(made, ensure_ascii=False, separators=(",", ":"))
    expect(text.rfind(',"videos":{') > text.rfind('"aliases"') and text.endswith("}}"),
           "written, the list is found from the end of the file")
    # Namesakes (2026-11-30). Made up.
    expect(origin_claims("먼 길 - 홍길동, 김영희 (원곡- 김철수)") == ["김철수"]
           and origin_claims("먼 길 -홍길동(작사,작곡가), 김영희 (원곡- 하나2집)") == ["하나", "홍길동"]
           and origin_claims("먼 길 (작사 작곡 Ann Lee)") == ["Ann Lee"] and origin_claims("먼 길 | 홍길동 작곡 / 첫 줄") == ["홍길동"]
           and origin_claims("먼 길 - 홍길동 목사(원곡자), 김영희") == ["홍길동"],
           f"who a title says the song is by: {origin_claims('먼 길 -홍길동(작사,작곡가), 김영희 (원곡- 하나2집)')}, "
           f"{origin_claims('먼 길 (작사 작곡 Ann Lee)')}, {origin_claims('먼 길 - 홍길동 목사(원곡자), 김영희')}")
    expect(origin_claims("먼 길 (우리 팀 자작곡) - 어느 팀") == [] and origin_claims("[작곡가프로젝트] 먼 길") == []
           and origin_claims("먼 길 [새 버전] (원곡자 허락받음...)") == [] and origin_claims("먼 길 | 어느 팀") == [],
           f"…and where it names nobody: {origin_claims('[작곡가프로젝트] 먼 길')}, {origin_claims('먼 길 [새 버전] (원곡자 허락받음...)')}")
    named = {"version": 1, "made": "2026-01-01", "sources": [{"id": "d1", "kind": "discography", "name": "가나워십"}],
             "songs": [{"id": "c0001", "title": "먼 길", "variants": ["먼 길을 걸어"], "releases": [{"src": "d1", "album": "첫"}], "charts": []},
                       {"id": "c0002", "title": "푸른 언덕", "by": ["김철수"], "charts": []},
                       {"id": "c0003", "title": "이름 없는 노래", "charts": []},
                       {"id": "c0004", "title": "같은 제목", "charts": []}, {"id": "c0005", "title": "같은 제목", "charts": []}]}
    said = {"channels": [["UC1", "가나워십"], ["UC2", "홍길동"]],
            "videos": [["a", "먼 길 | 가나워십", 0, "2026-01-01", 240], ["b", "먼 길 - 홍길동(작사,작곡가)", 1, "2026-02-01", 240],
                       ["c", "먼 길 - 김영희 (원곡- 김철수)", 1, "2026-03-01", 240], ["d", "푸른 언덕 (원곡- 김철수)", 1, "2026-03-02", 240],
                       ["e", "이름 없는 노래 (원곡- 김철수)", 1, "2026-03-03", 240],
                       ["f", "먼 길 (원곡- 박영수)", 0, "2026-03-04", 240]],
            "songs": [["먼길", "먼 길", 0, "", [], [0, 1, 2, 5], "c0001"], ["푸른언덕", "푸른 언덕", 0, "", [], [3], "c0002"],
                      ["이름없는노래", "이름 없는 노래", 0, "", [], [4], "c0003"]]}
    asks = same_title_candidates(named, said, [])
    expect([(a["song"], a["channel"], a["says"]) for a in asks] == [("c0001", "UC2", ["홍길동"])],
           f"to judge: a title that names someone the song is not known by — once a channel; not one that names its own "
           f"writer, nor one on the channel of the team it is known by, nor a song nobody is known for: {[(a['song'], a['channel'], a['says']) for a in asks]}")
    for verdict in (True, False):
        judged = [{"title": "먼 길을 걸어", "channel": "UC2", "another": verdict}]
        expect(same_title_candidates(named, said, judged) == [], "judged either way, it is not asked again")
    notes = []
    count = apply_apart([{"title": "먼길", "channel": "UC2", "another": True}, {"title": "먼 길", "channel": "UC2", "another": True},
                         {"title": "푸른 언덕", "channel": "UC2", "another": False},
                         {"title": "같은 제목", "channel": "UC2", "another": True}], named["songs"], notes)
    expect(count == 1 and named["songs"][0].get("apart") == ["UC2"] and all("apart" not in s for s in named["songs"][1:]),
           f"judged another: the one song of that title says which channel, once; judged the same says nothing: "
           f"{[s.get('apart') for s in named['songs']]}")
    expect(len(notes) == 1 and "2 songs" in notes[0], f"a title two songs go by is said, and marks neither: {notes}")
    apply_apart([], named["songs"], [])
    expect(all("apart" not in s for s in named["songs"]), "a judgement taken back is taken off the song")
    again = attach_videos(made, {**section, "songs": section["songs"][:1]})
    expect({s["id"]: s.get("videos") for s in made["songs"]} == {"c0001": ["v2", "v1", "v7"], "c0002": None, "c0003": None}
           and again["songs with videos"] == 1, "put in again, the videos are these and not the last ones too")
    bare = catalog()
    expect(not attach_videos(bare, None) and VIDEOS_KEY not in bare and "videos" not in bare["songs"][1],
           "with no videos read, a catalog has none — not the ones it was built with before")
    print("\nall passed" if not failures else f"\n{len(failures)} FAILED")
    sys.exit(1 if failures else 0)


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "check-videos":
        cmd_check_videos()
        return
    if len(sys.argv) == 2 and sys.argv[1] == "check-joins":
        cmd_check_joins()
        return
    if len(sys.argv) == 2 and sys.argv[1] == "check-releases":
        cmd_check_releases()
        return
    if len(sys.argv) == 2 and sys.argv[1] == "check-ids":
        cmd_check_ids()
        return
    if len(sys.argv) == 2 and sys.argv[1] == "check-bible":
        cmd_check_bible()
        return
    if len(sys.argv) < 3 or sys.argv[1] not in ("pages", "build", "videos", "themes"):
        sys.exit(__doc__)
    config = load_config(sys.argv[2])
    if sys.argv[1] == "pages":
        cmd_pages(config)
    elif sys.argv[1] == "videos":
        cmd_videos(config, sys.argv[3] if len(sys.argv) > 3 else None)
    elif sys.argv[1] == "themes":
        cmd_themes(config, sys.argv[3] if len(sys.argv) > 3 else None)
    else:
        cmd_build(config, sys.argv[3] if len(sys.argv) > 3 else None)


if __name__ == "__main__":
    main()
