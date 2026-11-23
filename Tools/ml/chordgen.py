"""
chordgen.py — synthetic chord rows for training the chord reader.

WHY THIS EXISTS: the reader that ChordGlyphs replaced told ♭ from ♯ from a
letter by hand-written pixel rules, tuned on the few charts it had seen; a
new font broke them (a bold 「b」-shaped ♭ read as ♯, 2026-11-08). A model
learns the shapes instead — but only from examples, and the team's charts
are copyrighted and few. So the examples are drawn: the strip above a staff
where a lead sheet prints its chords, in many fonts, sizes and printings,
with everything else a real strip holds around them — notes rising from the
staff, the previous system's lyrics, section boxes, bar numbers, volta
brackets, watermarks, scanner blur and JPEG.

The real charts never train it: they only judge it
(Tools/bench-score-ocr.swift on SolaPraise-testdata/ocr-bench).

What a strip is must match ScoreRecognition.staves(in:): from up to five
staff spacings above the staff's top line down to 0.2 spacings above it,
the page's full width. The model sees it scaled to HEIGHT pixels high.

Labels are the chords as printed, left to right, one space between chords:
「Bb Gm7 F/A Eb」. ♭ and ♯ are written b and #, raised parts inline.

Run (fonts: a folder of extra .otf/.ttf, e.g. MuseScore's and Steinberg's
OFL music text fonts):
    python chordgen.py <fonts> <outdir> <count>     # writes PNGs + labels.tsv to look at
"""

import glob
import io
import json
import math
import os
import random
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HEIGHT = 64
STACKED = 0.2
# A chart that writes every minor as a dash: 「F#-7」, 「E-」 (r13). A band's
# scanned charts are set this way, and the model read 「F#-7」 as 「F#7」 —
# 190 of a band's 2,327 chords, the m of every minor seventh lost
# (2026-11-22). Labelled with the m, as the chord is.
DASH_MINOR = 0.12
# Strokes beside a major chord that are not its dash (r13b): a line's end
# hook 「¬」, a triplet's bracket, an ending's line along the chord's top,
# a long or dashed line after it. Taught the dash, r13 read such majors
# as minors — 「A ¬」 as Am, 「B♭」 under a triplet as B♭m, 「1. D」 as Dm
# (2026-11-23). Drawn in this share of strips, labelled as printed.
DECOY = 0.15

# MARK: - Fonts

# Families a chart is printed in. Decorative and script faces are left out:
# no worship chart sets its chords in Zapfino.
LETTER_FAMILIES = [
    "Helvetica", "Arial", "Times", "Georgia", "Verdana", "Tahoma", "Trebuchet",
    "Palatino", "Baskerville", "Optima", "Futura", "Gill Sans", "Avenir", "Menlo",
    "Courier", "Apple SD Gothic Neo", "AppleGothic", "AppleMyungjo", "Hiragino Sans",
    "Charter", "Iowan", "Hoefler", "Didot", "Cochin", "Big Caslon", "Athelas",
    "Microsoft Sans Serif", "DIN", "Edwin", "FreeSerif", "MuseJazz", "Petaluma",
    "Bodoni 72", "Lucida Grande", "Geneva", "Monaco", "Seravek", "Avenir Next",
]
# Faces whose ♭ and ♯ a chart borrows when its letters' face has none.
ACCIDENTAL_FACES = ["BravuraText", "MuseJazz", "Petaluma", "FreeSerif",
                    "Apple Symbols", "Arial Unicode", "Helvetica Neue", "Menlo",
                    "Apple SD Gothic Neo", "Edwin"]
HANGUL_FACES = ["Apple SD Gothic Neo", "AppleGothic", "AppleMyungjo", "Arial Unicode"]


def inventory(extra_dir, cache):
    """Every face on the Mac (and in extra_dir) by what it can draw."""
    extra_dir = os.path.abspath(extra_dir)
    if os.path.exists(cache):
        faces = json.load(open(cache))
        # A face that cannot be opened fails each strip it is picked for,
        # and a strip that fails is drawn again: a missing face would
        # quietly take every clef, key signature and music-font chord out
        # of training, as a relative path once did run from another folder.
        for f in faces:
            if not os.path.isabs(f["path"]):
                f["path"] = os.path.join(extra_dir, os.path.basename(f["path"]))
        missing = sorted({f["path"] for f in faces if not os.path.exists(f["path"])})
        if missing:
            sys.exit("fonts missing (rebuild %s?): %s" % (cache, ", ".join(missing)))
        return faces
    from fontTools.ttLib import TTCollection, TTFont
    paths = (glob.glob("/System/Library/Fonts/*.tt?") + glob.glob("/System/Library/Fonts/Supplemental/*.tt?")
             + glob.glob("/Library/Fonts/*.[ot]t?") + glob.glob(os.path.join(extra_dir, "*.[ot]t?")))
    faces = []
    for path in paths:
        try:
            fonts = TTCollection(path).fonts if path.endswith("ttc") else [TTFont(path, lazy=True)]
        except Exception:
            continue
        for index, font in enumerate(fonts):
            try:
                cmap = font.getBestCmap() or {}
                name = font["name"].getDebugName(4) or ""
            except Exception:
                continue
            # Small capitals draw 「m」 as an 「M」: the label would lie.
            if name.startswith(".") or "Smallcaps" in name or " SC" in name:
                continue
            has = lambda s: all(ord(c) in cmap for c in s)
            faces.append({"path": path, "index": index, "name": name,
                          "latin": has("ABCDEFGmajsudi0123456789/#()+°"),
                          "accidentals": has("♭♯"), "degree": has("°"), "hangul": has("가나다라")})
    json.dump(faces, open(cache, "w"))
    return faces


class Fonts:
    def __init__(self, extra_dir, cache):
        faces = inventory(extra_dir, cache)

        def by(families, need):
            groups = {}
            for f in faces:
                for fam in families:
                    if f[need] and f["name"].startswith(fam):
                        groups.setdefault(fam, []).append(f)
            return groups
        # Sampled by family, then face: Hiragino's twenty weights must not
        # outvote Times.
        self.letters = by(LETTER_FAMILIES, "latin")
        self.accidentals = by(ACCIDENTAL_FACES, "accidentals")
        self.hangul = by(HANGUL_FACES, "hangul")
        # A SMuFL face draws clefs and key signatures at private codepoints.
        self.smufl = [f for f in faces if f["name"] == "BravuraText"]   # Leland Text has no clefs
        self.cache = {}

    def music(self):
        """A SMuFL face, for clefs and the key signature."""
        return random.choice(self.smufl) if self.smufl else None

    def pick(self, groups, italic=False):
        family = random.choice(list(groups))
        faces = groups[family]
        slanted = [f for f in faces if any(w in f["name"] for w in ("Italic", "Oblique"))]
        if italic and slanted:   # bar numbers: italic more often than not
            return random.choice(slanted)
        # Italic chords exist (MuseJazz, a Finale default) but are rare.
        upright = [f for f in faces if f not in slanted]
        if upright and random.random() < 0.9:
            faces = upright
        return random.choice(faces)

    def font(self, face, size):
        key = (face["path"], face["index"], int(size))
        if key not in self.cache:
            if len(self.cache) > 3000:
                self.cache.clear()
            self.cache[key] = ImageFont.truetype(face["path"], max(4, int(size)), index=face["index"])
        return self.cache[key]


# MARK: - Chords

NAMES = ["C", "D", "E", "F", "G", "A", "B"]
NATURAL = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
MAJOR = [0, 2, 4, 5, 7, 9, 11]
# Keys a chart is written in, with how they spell: flats or sharps.
KEYS = ["C", "G", "D", "A", "E", "B", "F#", "F", "Bb", "Eb", "Ab", "Db", "Gb"]

# Qualities by scale degree, roughly as often as worship charts use them.
# A plain raised 9 after a root — 「C⁹」 — was drawn only on V and rarely,
# while a raised small 「o」 (°) was common: r7 read a chart's 「C⁹」 (IV9)
# as 「C°」. It is drawn on IV, I and off the key too.
DEGREE_QUALITIES = {
    0: [("", 40), ("2", 6), ("maj7", 4), ("M7", 3), ("add9", 3), ("(add2)", 1), ("(add9)", 2), ("sus4", 3),
        ("6", 2), ("sus2", 2), ("add2", 3), ("Maj7", 1), ("6/9", 0.5), ("9", 0.5)],
    1: [("m", 30), ("m7", 25), ("m9", 2), ("m11", 1), ("7", 2), ("", 2), ("m(add9)", 0.5)],
    2: [("m", 25), ("m7", 15), ("", 2), ("7", 3)],
    3: [("", 35), ("maj7", 5), ("M7", 4), ("2", 5), ("add9", 3), ("6", 2), ("m", 3), ("m6", 2), ("(add9)", 1),
        ("sus2", 1), ("maj9", 0.5), ("9", 3), ("add2", 1)],
    4: [("", 35), ("7", 12), ("sus4", 8), ("sus", 3), ("7sus4", 3), ("(sus4)", 1), ("9", 1), ("13", 0.5),
        ("sus2", 1), ("11", 0.5), ("7(b9)", 0.3)],
    5: [("m", 30), ("m7", 18), ("m9", 1), ("m11", 1), ("", 2), ("7", 2)],
    6: [("dim", 6), ("°", 3), ("m7b5", 3), ("ø", 1), ("m7(b5)", 1), ("dim7", 1), ("°7", 1), ("", 2), ("7", 2)],
}
CHROMATIC_QUALITIES = [("", 20), ("7", 15), ("m", 8), ("m7", 5), ("dim", 4), ("°", 2), ("aug", 2), ("+", 2),
                       ("sus4", 2), ("m6", 2), ("7sus4", 1), ("dim7", 1), ("m(maj7)", 0.3), ("+7", 0.3), ("9", 1)]


def weighted(pairs):
    total = sum(w for _, w in pairs)
    r = random.uniform(0, total)
    for item, w in pairs:
        r -= w
        if r <= 0:
            return item
    return pairs[-1][0]


def spell(pc, flats):
    """A pitch class as a chart in this key writes it."""
    for name in NAMES:
        if NATURAL[name] == pc:
            return name
    if flats:
        return next(n + "b" for n in NAMES if (NATURAL[n] - 1) % 12 == pc)
    return next(n + "#" for n in NAMES if (NATURAL[n] + 1) % 12 == pc)


def key_root(key):
    return (NATURAL[key[0]] + (1 if "#" in key else -1 if "b" in key[1:] else 0)) % 12


def sample_row(n):
    """n chords as a chart in one key prints them, in order."""
    key = random.choice(KEYS)
    tonic = key_root(key)
    flats = "b" in key[1:] or key == "F"
    if random.random() < 0.1:
        flats = not flats            # a chart spelled against its key
    chords = []
    run_open = False
    for i in range(n):
        if random.random() < 0.82:
            degree = random.choices(range(7), weights=[22, 8, 5, 18, 20, 14, 2])[0]
            pc = (tonic + MAJOR[degree]) % 12
            quality = weighted(DEGREE_QUALITIES[degree])
        else:
            degree = None
            pc = random.randrange(12)
            quality = weighted(CHROMATIC_QUALITIES)
        root = spell(pc, flats)
        if random.random() < 0.015:  # the rare enharmonic: E#, Cb, Fb, B#
            root = random.choice(["E#", "Cb", "Fb", "B#", "Gb", "C#"])
        chord = root + quality
        r = random.random()
        if r < 0.22:
            # A slash bass: a chord tone, or a step of a walking bass.
            step = random.choice([4, 3, 7, 7, 10, 11, 2, 9, 5, 1])
            if "m" in quality.split("aj")[0] and step == 4:
                step = 3
            bass = spell((pc + step) % 12, flats)
            if random.random() < 0.02:
                bass = random.choice(["E#", "Cb", "B#"])
            chord += "/" + bass
        elif r < 0.24:
            chord = "/" + spell((pc + random.choice([0, 2, 4, 5, 7, 9, 10, 11])) % 12, flats)
        chords.append(chord)
    # Optional chords: one in brackets, or a run opened and closed.
    r = random.random()
    if r < 0.04 and chords:
        i = random.randrange(len(chords))
        chords[i] = "(" + chords[i] + ")"
    elif r < 0.08 and len(chords) >= 2:
        i = random.randrange(len(chords) - 1)
        j = random.randrange(i + 1, len(chords))
        chords[i] = "(" + chords[i]
        chords[j] = chords[j] + ")"
    return chords


# MARK: - Drawing one chord

class Style:
    """How one chart prints its chords — kept for the whole row."""

    def fit(self, room):
        """Raised parts kept inside the strip: `room`, in caps, above the
        baseline. A tall chord near the strip's top had its 7 cut off and
        still labelled — the label lied."""
        for rise, scale in (("raised_rise", "raised_scale"), ("high_rise", "high_scale")):
            r, k = getattr(self, rise), getattr(self, scale)
            if r + k > room - 0.05:
                r = max(0.25, room - 0.05 - k)
                k = max(0.45, min(k, room - 0.05 - r))
                setattr(self, rise, r)
                setattr(self, scale, k)
        if self.stacked and self.acc_up:
            self.accidental_rise = min(self.accidental_rise, 0.1)

    def __init__(self, fonts, cap):
        self.face = fonts.pick(fonts.letters)
        self.cap = cap                                  # letter height, pixels
        self.size = cap / random.uniform(0.66, 0.75)    # font size giving that cap height
        r = random.random()
        # Where ♭ and ♯ come from: the letters' own face, a music face, or
        # typed as b and #.
        if r < 0.3 and self.face["accidentals"]:
            self.accidental_face = self.face
        elif r < 0.75:
            self.accidental_face = fonts.pick(fonts.accidentals)
        else:
            self.accidental_face = None
        self.bold_b = random.random() < 0.15              # a ♭ drawn as a bold 「b」
        self.accidental_scale = random.uniform(0.65, 1.15)
        self.accidental_rise = random.uniform(-0.05, 0.35)
        self.raised = random.random() < 0.45             # 7, sus4, (add9) raised and small
        self.raised_scale = random.uniform(0.55, 0.78)
        self.raised_rise = random.uniform(0.25, 0.55)
        self.small_bass = random.random() < 0.15         # 「D/G」 with the bass small, low
        self.spaced = random.random() < 0.08             # 「A m7」
        self.tracking = random.uniform(-0.04, 0.08)
        # A music font's ♭ set with room either side, 「B ♭ /C」: one chord,
        # read as 「B♭」 and 「/C」 until the model had seen it (2026-11-09).
        self.accidental_pad = random.uniform(0.08, 0.35) if random.random() < 0.25 else 0.0
        self.degree_glyph = random.random() < 0.6
        # The dash for a minor: a hyphen mostly, sometimes a minus or an en
        # dash; as wide and as high as the face sets it, a little either way.
        self.dash_minor = random.random() < DASH_MINOR
        self.dash_glyph = random.choice(["-", "-", "-", "\u2212", "\u2013"])
        self.dash_scale = random.uniform(0.85, 1.1)
        self.dash_rise = random.uniform(-0.08, 0.1)
        # STACKED (2026-11-15): a Korean praise print's 「B⁷ₘ」 — the quality
        # small and low (m, maj, add, sus, dim), the number and often the
        # root's ♯ small and high, both at one place after the root. Every
        # such chord read wrong on a chart a team played from (0 of 27).
        # Of the rest, so that a fifth of all strips stay stacked, as r9b set.
        self.stacked = not self.dash_minor and random.random() < STACKED / (1 - DASH_MINOR)
        self.low_scale = random.uniform(0.5, 0.75)
        self.low_drop = random.uniform(-0.12, 0.12)      # the low part's baseline, in caps below the root's
        self.high_scale = random.uniform(0.5, 0.75)
        self.high_rise = random.uniform(0.45, 0.8)
        # Over the low word's start, its end or between: 「D⁴sus」 sets its 4
        # over 「us」, 「A⁷maj」 its 7 over 「aj」 (2026-11-15).
        self.high_align = random.choice([0.0, 1.0, random.random()])
        self.high_shift = random.uniform(-0.05, 0.2)
        # The bass in the low lane, under the number: 「A⁷/G」 with 「/G」 low
        # and the 7 over its slash — read 「A/G」 until drawn so.
        self.bass_low = random.random() < 0.7
        self.bass_scale = random.uniform(0.6, 0.9)
        self.acc_up = random.random() < 0.6              # 「F^{#7}_m」: the root's ♯ up with the number
        self.dash_b5 = random.random() < 0.5             # 「7-5」 for 7♭5


def split_chord(chord):
    """「(Bbm7/D)」 → ('(', 'B', 'b', 'm', '7', '/D', ')')."""
    pre = "(" if chord.startswith("(") else ""
    rest_of = chord[len(pre):]
    # A closing bracket that closes nothing inside the chord closes the
    # optional run: 「F#m)」, 「(E7)」 — not the one in 「G(sus4)」.
    post = ")" if rest_of.endswith(")") and rest_of.count(")") > rest_of.count("(") else ""
    body = rest_of[:len(rest_of) - len(post)]
    if body.startswith("/"):
        return pre, "", "", "", "", body, post
    bass = ""
    # A slash bass, not the slash of 「6/9」.
    if "/" in body and not body.endswith("6/9"):
        k = body.rfind("/")
        if body[k + 1:k + 2] in NATURAL:
            body, bass = body[:k], body[k:]
    letter = body[0]
    acc = body[1] if len(body) > 1 and body[1] in "#b" else ""
    rest = body[1 + len(acc):]
    minor = ""
    if rest.startswith("m") and not rest.startswith("maj"):
        minor, rest = "m", rest[1:]
    return pre, letter, acc, minor, rest, bass, post


LOW_WORDS = ["maj", "Maj", "add", "sus", "dim", "aug", "M", "m"]


def stack_parts(quality):
    """「m7」 → ('m', '7'), 「maj7」 → ('maj', '7'), 「add9」 → ('add', '9'),
    「7」 → ('', '7'); None for what a stacked print sets otherwise —
    brackets, 「7sus4」, 「m(maj7)」."""
    if not quality or "(" in quality or "/" in quality:
        return None
    low = next((w for w in LOW_WORDS if quality.startswith(w)), "")
    high = quality[len(low):]
    if any(c.isalpha() and c != "b" for c in high):
        return None
    return low, high


class Measure:
    """Stands in for ImageDraw to find where a chord would end."""

    def text(self, *args, **kwargs):
        pass


def draw_chord(img, draw, fonts, style, chord, x, baseline, ink):
    """Draws one chord with its left edge at x; returns its right edge."""
    pre, letter, acc, minor, rest, bass, post = split_chord(chord)
    font = fonts.font(style.face, style.size)
    cap = style.cap

    def text(s, size, rise=0.0, face=None):
        nonlocal x
        if not s:
            return
        f = fonts.font(face or style.face, size)
        for ch in s:
            draw.text((x, baseline - rise * cap), ch, font=f, fill=ink, anchor="ls")
            x += f.getlength(ch) + style.tracking * size

    def accidental(a, size_scale=1.0, rise=0.0):
        nonlocal x
        if not a:
            return
        glyph = {"b": "♭", "#": "♯"}[a]
        if style.bold_b and a == "b":
            bold = fonts.pick({"b": [f for f in fonts.letters.get("Arial", []) + fonts.letters.get("Helvetica", [])
                                     if "Bold" in f["name"]] or [style.face]})
            text("b", style.size * 0.8 * size_scale, rise + style.accidental_rise * 0.5, bold)
        elif style.accidental_face is None:
            text(a, style.size * size_scale * random.uniform(0.85, 1.0), rise)
        else:
            x += style.accidental_pad * style.size * size_scale
            text(glyph, style.size * style.accidental_scale * size_scale, rise + style.accidental_rise,
                 style.accidental_face)
            x += style.accidental_pad * style.size * size_scale

    text(pre, style.size)
    text(letter, style.size)
    parts = stack_parts(minor + rest) if style.stacked else None
    if parts is not None:
        low, high = parts
        if not (style.acc_up and acc):
            accidental(acc)
        start = x
        text(low, style.size * style.low_scale, -style.low_drop)
        low_end = x
        if bass and style.bass_low:
            text("/", style.size * style.bass_scale, -style.low_drop)
            text(bass[1], style.size * style.bass_scale, -style.low_drop)
            accidental(bass[2:], style.bass_scale, -style.low_drop)
            bass = ""
        lane_end = x
        if style.dash_b5:
            high = high.replace("b5", "-5")
        small = fonts.font(style.face, style.size * style.high_scale)
        high_w = sum(small.getlength(ch) for ch in (acc if style.acc_up else "") + high)
        x = start + max(0.0, low_end - start - high_w) * style.high_align + style.high_shift * cap
        if style.acc_up and acc:
            accidental(acc, style.high_scale, style.high_rise)
        for i, ch in enumerate(high):
            if ch in "b#" and i > 0:
                accidental(ch, style.high_scale, style.high_rise)
            else:
                text(ch, style.size * style.high_scale, style.high_rise)
        x = max(x, lane_end)
        rest = ""
        minor = ""
        acc = ""
    accidental(acc)
    if style.spaced and (minor or rest):
        x += cap * random.uniform(0.2, 0.45)
    if minor and style.dash_minor:
        text(style.dash_glyph, style.size * style.dash_scale, style.dash_rise)
    else:
        text(minor, style.size)
    if rest:
        if style.raised:
            # Digits, sus, add raised; a quality word may stay on the line.
            parts = rest.replace("°", "°")
            for ch in parts:
                if ch == "°" and not style.degree_glyph:
                    text("o", style.size * style.raised_scale * 0.8, style.raised_rise + 0.2)
                elif ch in "b#" and parts.find(ch) > 0:
                    accidental(ch, style.raised_scale, style.raised_rise)
                else:
                    text(ch, style.size * style.raised_scale, style.raised_rise)
        else:
            for i, ch in enumerate(rest):
                if ch in "b#" and i > 0 and rest[i - 1] in "(7":
                    accidental(ch, 0.85)
                elif ch == "°" and not style.degree_glyph:
                    text("o", style.size * 0.6, 0.45)
                else:
                    text(ch, style.size)
    if bass:
        if style.small_bass:
            text("/", style.size * 0.75, -0.15)
            text(bass[1], style.size * 0.75, -0.15)
            accidental(bass[2:], 0.75, -0.15)
        else:
            text("/", style.size)
            text(bass[1], style.size)
            accidental(bass[2:])
    text(post, style.size)
    return x


# MARK: - The rest of a strip

def hangul_words(k):
    return " ".join("".join(chr(0xAC00 + random.randrange(11172)) for _ in range(random.randint(1, 4)))
                    for _ in range(k))


def latin_words(k):
    vowels, cons = "aeiou", "bcdfghjklmnprstvwy"
    return " ".join("".join(random.choice(cons) + random.choice(vowels) for _ in range(random.randint(1, 3)))
                    for _ in range(k))


SECTION_LABELS = ["Verse", "Chorus", "Pre-Chorus", "Bridge", "Intro", "Outro", "Interlude", "Tag", "Ending",
                  "V1", "V2", "C", "Verse 1, 2", "Chorus 1", "A", "B", "후렴", "1절", "간주", "Coda"]


def draw_staff(draw, fonts, w, top, sp, ink, row_start):
    """The top of the staff the chords stand over: its lines, bar lines, and
    at the start of a row the clef and key signature, which rise above it."""
    thick = max(1, int(sp * random.uniform(0.07, 0.13)))
    x0 = sp * random.uniform(0, 1.5) if row_start else 0
    for k in range(3):
        draw.line([(x0, top + k * sp), (w, top + k * sp)], fill=ink, width=thick)
    x = sp * random.uniform(6, 16)
    while x < w:
        draw.line([(x, top), (x, top + 4 * sp)], fill=ink, width=max(1, int(thick * random.uniform(1, 1.6))))
        x += sp * random.uniform(8, 22)
    if not row_start or random.random() < 0.15:
        return
    music = fonts.music()
    if music is None:
        return
    size = sp * 4                       # SMuFL: the em is a staff's height
    f = fonts.font(music, size)
    x = x0 + sp * random.uniform(0.3, 1.0)
    # The treble clef, its curl standing a space and a half above the staff.
    draw.text((x, top + 3 * sp), "\ue050", font=f, fill=ink, anchor="ls")
    x += sp * 3
    # A key signature: sharps from the top line, flats from the middle.
    count = random.choice([0, 0, 1, 1, 2, 2, 3, 4])
    sharp = random.random() < 0.5
    places = [0, 1.5, -0.5, 1.0] if sharp else [2.0, 0.5, 2.5, 1.0]
    for k in range(count):
        draw.text((x, top + places[k] * sp), "\ue262" if sharp else "\ue260", font=f, fill=ink, anchor="ls")
        x += sp * 1.1


def draw_notes(draw, fonts, w, staff_top, sp, ink, ceiling):
    """Notes rising out of the staff below: heads on ledger lines, stems, beams.
    An engraver keeps them under the chords — ceiling — mostly. Half and
    whole notes are hollow, some dotted, some with a sharp or flat before
    them; a slur arches over a few: a hollow head under a slur, above the
    staff, read as 「G」 and 「C♭」 (r6 on a team's chart, 2026-11-09)."""
    if random.random() < 0.1:
        ceiling = 0
    heads = []
    music = fonts.music()
    x = random.uniform(sp * 6, sp * 10)
    while x < w - sp * 2:
        x += random.uniform(sp * 1.5, sp * 5)
        if random.random() < 0.55:
            continue
        head_y = staff_top - sp * random.choice([-1, -0.5, 0, 0.5, 1, 1.5, 2, 2.5]) * random.choice([1, 1, 0.5])
        head_y = max(head_y, ceiling + sp * 0.6)
        kind = random.choices(["filled", "half", "whole"], weights=[0.6, 0.3, 0.1])[0]
        rx, ry = sp * (0.8 if kind == "whole" else 0.65), sp * 0.45
        if head_y < staff_top - sp:
            for ly in range(1, int((staff_top - head_y) / sp) + 1):
                yy = staff_top - ly * sp
                draw.line([(x - sp, yy), (x + sp, yy)], fill=ink, width=max(1, int(sp * 0.1)))
        if kind == "filled":
            draw.ellipse([x - rx, head_y - ry, x + rx, head_y + ry], fill=ink)
        else:
            draw.ellipse([x - rx, head_y - ry, x + rx, head_y + ry], outline=ink,
                         width=max(1, int(sp * random.uniform(0.12, 0.22))))
        heads.append((x, head_y))
        if random.random() < 0.15:  # a dot, in the space
            dy = -sp * 0.25 if abs((staff_top - head_y) / sp - round((staff_top - head_y) / sp)) < 0.25 else 0
            r = sp * 0.17
            draw.ellipse([x + rx * 1.7 - r, head_y + dy - r, x + rx * 1.7 + r, head_y + dy + r], fill=ink)
        if music is not None and random.random() < 0.08:  # a sharp, flat or natural before it
            glyph = random.choice(["\ue262", "\ue260", "\ue261"])
            draw.text((x - rx - sp * 1.3, head_y), glyph, font=fonts.font(music, sp * 4), fill=ink, anchor="ls")
        if kind == "whole":
            continue
        if random.random() < 0.6:   # a stem up, maybe beamed
            top = max(head_y - sp * random.uniform(2.5, 3.5), ceiling + sp * 0.2)
            draw.line([(x + rx * 0.9, head_y), (x + rx * 0.9, top)], fill=ink, width=max(1, int(sp * 0.12)))
            if random.random() < 0.4:
                slope = random.uniform(0, sp)
                draw.polygon([(x + rx * 0.9, top), (x + rx * 0.9 + sp * 2.5, top + slope),
                              (x + rx * 0.9 + sp * 2.5, top + slope + sp * 0.5),
                              (x + rx * 0.9, top + sp * 0.5)], fill=ink)
        elif random.random() < 0.3:  # a tie or slur arching up
            draw.arc([x, head_y - sp * 1.5, x + sp * random.uniform(3, 8), head_y + sp * 0.5], 200, 340,
                     fill=ink, width=max(1, int(sp * 0.12)))
    # A slur over two to four notes, from head to head, above them.
    if len(heads) >= 2 and random.random() < 0.35:
        a = random.randrange(len(heads) - 1)
        b = min(len(heads) - 1, a + random.randint(1, 3))
        x0, x1 = heads[a][0], heads[b][0]
        high = min(y for _, y in heads[a:b + 1])
        top = max(ceiling, high - sp * random.uniform(1.2, 2.2))
        draw.arc([x0 - sp * 0.3, top, x1 + sp * 0.3, high + sp * random.uniform(0.6, 1.4)], 195, 345,
                 fill=ink, width=max(1, int(sp * random.uniform(0.1, 0.18))))


def draw_staff_above(draw, w, floor, sp, ink):
    """The lower staff of a piano score's system above: its bottom lines at
    the top of the strip, with notes and ledger lines hanging under it,
    kept above the chords' line (floor)."""
    bottom = floor - sp * random.uniform(1.0, 4.0)
    if bottom < -sp * 2:
        return
    thick = max(1, int(sp * random.uniform(0.07, 0.13)))
    for k in range(3):
        y = bottom - k * sp
        if y > 0:
            draw.line([(0, y), (w, y)], fill=ink, width=thick)
    x = random.uniform(sp * 2, sp * 6)
    while x < w - sp:
        x += random.uniform(sp * 1.5, sp * 5)
        if random.random() < 0.5:
            continue
        head = bottom + sp * random.choice([0.5, 1, 1.5, 2]) * random.choice([1, 1, 0.5])
        if head > floor - sp * 0.3 or head < sp * 0.3:
            continue
        rx, ry = sp * 0.65, sp * 0.45
        for ly in range(1, int((head - bottom) / sp) + 1):
            draw.line([(x - sp, bottom + ly * sp), (x + sp, bottom + ly * sp)], fill=ink, width=thick)
        draw.ellipse([x - rx, head - ry, x + rx, head + ry], fill=ink)
        draw.line([(x - rx * 0.9, head), (x - rx * 0.9, max(0, head - sp * 3))], fill=ink, width=thick)


HYMN_TEMPI = ["보통으로", "조금 빠르게", "힘차게", "느리게", "조용히", "기쁘게"]
HYMN_CREDITS = ["P. Kyle, 1991", "L. N. Morris(1862-1929)", "W. Gladden, 1879", "IRREG.", "10.10.10.9.REF.",
                "MARYTON: 8.8.8.8.", "H. P. Smith, 1874", "(시 56:3)", "(계 17:14)", "8.7.8.7.D."]


def draw_hymn_head(draw, fonts, w, floor, sp, ink):
    """Above a hymnal's first system: how to sing it, at the left, and who
    wrote it or its metre, at the right — above the chords' line."""
    y = floor - sp * random.uniform(0.0, 0.8)
    if y < sp:
        return
    f = fonts.font(fonts.pick(fonts.hangul), sp * random.uniform(1.0, 1.4))
    draw.text((sp * random.uniform(1, 6), y), random.choice(HYMN_TEMPI), font=f, fill=ink, anchor="ls")
    credit = random.choice(HYMN_CREDITS)
    f = fonts.font(fonts.pick(fonts.letters), sp * random.uniform(0.9, 1.3))
    draw.text((w - f.getlength(credit) - sp * random.uniform(0.5, 3), y), credit, font=f, fill=ink, anchor="ls")


CREDIT_WORDS = ["Arrange by", "Arranged by", "Arr. by", "Arr.", "Words & Music by", "Words and Music by",
                "Music by", "Lyrics by", "Composed by", "Arrangement:", "작사·작곡", "편곡", "작곡", "Score by"]
SURNAMES = ["Kim", "Lee", "Park", "Choi", "Jung", "Kang", "Cho", "Yoon", "Jang", "Lim", "Han", "Shin",
            "Smith", "Brown", "Miller", "Davis", "Moore", "Taylor"]


def draw_credit(draw, fonts, w, floor, sp, ink):
    """Who wrote or arranged it, above the chords' line of the first system —
    「Arrange by …」 at the right, a publisher's name at the left. Its
    capitals are no chords: r7 read the 「A」 of 「Arrange by」 (2026-11-10)."""
    y = floor - sp * random.uniform(0.0, 0.8)
    size = sp * random.uniform(0.9, 1.5)
    if y < size * 0.8:
        return
    word = random.choice(CREDIT_WORDS)
    if random.random() < 0.5:
        name = hangul_words(1)
        f = fonts.font(fonts.pick(fonts.hangul), size)
        text = word + " " + name
    else:
        name = random.choice("ABCDEFGHJKMNPRSTWY") + ". " + random.choice(SURNAMES)
        f = fonts.font(fonts.pick(fonts.letters, italic=random.random() < 0.3), size)
        text = word + " " + name
    width = f.getlength(text)
    right = random.random() < 0.7
    x = w - width - sp * random.uniform(0.3, 4) if right else sp * random.uniform(1, 12)
    if x > 0:
        draw.text((x, y), text, font=f, fill=ink, anchor="ls")
    if right and random.random() < 0.3:   # a publisher's mark at the left: 「… Score」, 「… Music」
        mark = latin_words(1).capitalize() + random.choice([" Score", " Music", " Worship", " Publishing"])
        f = fonts.font(fonts.pick(fonts.letters), size)
        draw.text((sp * random.uniform(0.3, 4), y), mark, font=f, fill=ink, anchor="ls")


def draw_stray(draw, left, right, baseline, cap, sp, ink):
    """Ink beside a chord that is not part of it, where a stacked print
    puts its small parts — a note head, a dot, a slur's end, a stem — so
    the reader learns a raised 7 by its shape, not by there being ink up
    there (a quick stacked run read hymns' 「A」 as A7, 2026-11-15)."""
    x = random.uniform(right - cap * 0.3, right + cap * 0.4)
    y = baseline - cap * random.uniform(0.9, 1.5) if random.random() < 0.6 else baseline + cap * random.uniform(0.1, 0.45)
    kind = random.random()
    if kind < 0.4:
        w, h = sp * random.uniform(0.9, 1.3), sp * random.uniform(0.7, 0.9)
        draw.ellipse([x, y - h / 2, x + w, y + h / 2], fill=ink)
        if random.random() < 0.5:
            sx = x + w - 1 if random.random() < 0.5 else x
            draw.line([(sx, y), (sx, y + random.choice([-1, 1]) * sp * 3)], fill=ink, width=max(1, int(sp * 0.1)))
    elif kind < 0.6:
        r = max(1.0, sp * random.uniform(0.15, 0.3))
        draw.ellipse([x - r, y - r, x + r, y + r], fill=ink)
    elif kind < 0.85:
        a = random.uniform(1, 3) * sp
        draw.arc([x - a, y - a * 0.3, x + a, y + a * 0.3], random.choice([0, 180]), random.choice([180, 360]),
                 fill=ink, width=max(1, int(sp * random.uniform(0.1, 0.2))))
    else:
        draw.line([(x, y - sp * 1.5), (x, y + sp * 1.5)], fill=ink, width=max(1, int(sp * 0.1)))


def draw_decoy(draw, fonts, left, right, baseline, cap, sp, ink, room, floor):
    """A stroke after a chord that is not part of it (DECOY), kept within
    `room` past its right edge and clear of the chord before (`floor`,
    its right edge). Each is set apart from where a minor's
    dash stands — straight after the root, alone — by a gap, a hook, a
    number, its height or its length."""
    width = max(1, int(sp * random.uniform(0.08, 0.14)))
    kind = random.choices(["hook", "tuplet", "ending", "line"], weights=[0.3, 0.25, 0.2, 0.25])[0]
    if kind == "hook":
        # The end of a line of text — 「rit.」, a pedal — turned down.
        x0 = right + cap * random.uniform(0.25, 0.7)
        x1 = x0 + cap * random.uniform(0.5, 1.5)
        if x1 - right > room:
            return
        y = baseline - cap * random.uniform(0.3, 0.75)
        draw.line([(x0, y), (x1, y)], fill=ink, width=width)
        draw.line([(x1, y), (x1, y + cap * random.uniform(0.25, 0.6))], fill=ink, width=width)
    elif kind == "tuplet":
        # A triplet's bracket over the notes after the chord: 「⌐— 3 —¬」.
        x0 = right + cap * random.uniform(0.2, 0.8)
        x1 = x0 + cap * random.uniform(2.0, 5.0)
        if x1 - right > room:
            return
        y = baseline - cap * random.uniform(-0.1, 0.5)
        f = fonts.font(fonts.pick(fonts.letters, italic=random.random() < 0.7), cap * random.uniform(0.5, 0.8))
        mid = (x0 + x1) / 2
        half = f.getlength("3") / 2 + cap * 0.15
        tick = cap * random.uniform(0.25, 0.5) * random.choice([1, -1])
        draw.line([(x0, y + tick), (x0, y), (mid - half, y)], fill=ink, width=width)
        draw.line([(mid + half, y), (x1, y), (x1, y + tick)], fill=ink, width=width)
        draw.text((mid - half + cap * 0.15, y + cap * 0.25), "3", font=f, fill=ink, anchor="ls")
    elif kind == "ending":
        # An ending's line along the chord's top, from before it to past it.
        x0 = max(left - cap * random.uniform(0.4, 1.6), floor + cap * 0.15)
        x1 = right + min(room, cap * random.uniform(1.0, 6.0))
        if x0 < 0 or x0 > left - cap * 0.1:
            return
        y = baseline - cap * random.uniform(0.95, 1.2)
        draw.line([(x0, y + cap * random.uniform(0.6, 1.2)), (x0, y), (x1, y)], fill=ink, width=width)
        if left - x0 > cap * 0.9 and random.random() < 0.7:
            f = fonts.font(fonts.pick(fonts.letters), cap * random.uniform(0.5, 0.7))
            draw.text((x0 + cap * 0.12, y + cap * 0.65), random.choice(["1.", "2.", "3."]), font=f, fill=ink, anchor="ls")
    else:
        # A line held after the chord: solid, or three or more dashes.
        x0 = right + cap * random.uniform(0.3, 1.0)
        x1 = x0 + cap * random.uniform(2.0, 8.0)
        x1 = min(x1, right + room)
        if x1 - x0 < cap * 2.0:
            return
        y = baseline - cap * random.uniform(0.0, 0.6)
        if random.random() < 0.5:
            draw.line([(x0, y), (x1, y)], fill=ink, width=width)
        else:
            dash, space = cap * random.uniform(0.3, 0.6), cap * random.uniform(0.25, 0.5)
            if (x1 - x0) < 3 * dash + 2 * space:
                return
            x = x0
            while x + dash <= x1:
                draw.line([(x, y), (x + dash, y)], fill=ink, width=width)
                x += dash + space


def draw_boxed(draw, fonts, x, y, sp, ink):
    face = fonts.pick(fonts.letters)
    f = fonts.font(face, sp * random.uniform(1.2, 1.8))
    label = random.choice(SECTION_LABELS)
    if any("가" <= c <= "힣" for c in label):
        f = fonts.font(fonts.pick(fonts.hangul), sp * 1.5)
    box = draw.textbbox((x, y), label, font=f, anchor="ls")
    pad = sp * 0.25
    draw.text((x, y), label, font=f, fill=ink, anchor="ls")
    if random.random() < 0.75:
        draw.rectangle([box[0] - pad, box[1] - pad, box[2] + pad, box[3] + pad], outline=ink,
                       width=max(1, int(sp * 0.1)))
    return box[2] + pad


def draw_volta(draw, fonts, x0, x1, y, sp, ink):
    draw.line([(x0, y), (x1, y)], fill=ink, width=max(1, int(sp * 0.1)))
    draw.line([(x0, y), (x0, y + sp * 1.5)], fill=ink, width=max(1, int(sp * 0.1)))
    f = fonts.font(fonts.pick(fonts.letters), sp * 1.1)
    draw.text((x0 + sp * 0.3, y + sp * 1.2), random.choice(["1.", "2.", "1.2.", "3."]), font=f, fill=ink, anchor="ls")


# MARK: - A strip

def strip(fonts):
    """One strip above a staff, and the chords printed in it."""
    sp = random.uniform(9, 30)                      # staff spacing, pixels, as rendered
    band = random.choices([random.uniform(4.4, 5.0), random.uniform(2.6, 4.4)], weights=[0.7, 0.3])[0]
    h = int(sp * band)                              # down to 0.2 spacings above the staff
    # The app reads down past the staff's top line, into its first space —
    # so a staff found a space too high (a beam taken for its top line)
    # does not cut the chords in half. Sometimes it was found that high.
    staff_top = h + sp * 0.2
    below = sp * random.uniform(0.7, 1.3) if random.random() < 0.88 else -sp * random.uniform(0.0, 0.6)
    full = max(int(staff_top + below), int(h * 0.8))
    # A piece of a row, not a whole page across: the model is convolutional
    # and sees a few chords' width of context either way, and a narrow
    # strip trains several times faster (a batch is as wide as its widest).
    w = int(sp * random.uniform(18, 55))
    paper = random.randint(225, 255)
    ink = random.randint(0, 70)
    img = Image.new("L", (w, full), paper)
    draw = ImageDraw.Draw(img)
    row_start = random.random() < 0.35

    # Ink that is not chords, behind them.
    if random.random() < 0.15:   # a watermark: big, grey
        f = fonts.font(fonts.pick(fonts.letters), sp * random.uniform(4, 9))
        draw.text((random.uniform(0, w * 0.7), h * random.uniform(0.6, 1.3)),
                  random.choice(["SAMPLE", "COPY", "PREVIEW", "SCORE", "Worship", "©"]),
                  font=f, fill=random.randint(170, 225), anchor="ls")
    # Chords printed in colour over a black score — a hymnal's blue — come
    # out grey, lighter than the notes.
    chord_ink = ink if random.random() < 0.75 else random.randint(70, 150)
    # The chords: how big, and how high above the staff.
    cap = sp * random.uniform(1.0, 2.0)
    style = Style(fonts, cap)
    baseline = h - sp * random.uniform(0.3, 3.0)
    baseline = max(cap * 1.05, baseline)
    style.fit(baseline / cap)
    if random.random() < 0.35:   # the system above: its lyrics, at the top, clear of the chords
        size = sp * random.uniform(1.0, 1.6)
        room = baseline - cap * 1.3 - sp * 0.4
        if room > size * 0.4:
            f = fonts.font(fonts.pick(fonts.hangul), size)
            y = random.uniform(min(room, size * 0.6), room)
            x = sp * random.uniform(5, 12)
            while x < w - sp * 4:
                word = hangul_words(1) if random.random() < 0.85 else latin_words(1)
                draw.text((x, y), word, font=f, fill=ink, anchor="ls")
                x += f.getlength(word) + sp * random.uniform(0.5, 3)
    if random.random() < 0.2:   # a piano score: the staff above hangs its lowest notes into the strip
        draw_staff_above(draw, w, baseline - cap * 1.3, sp, ink)
    if random.random() < 0.07 and row_start:   # a hymnal's head: 「보통으로」, 「P. Kyle, 1991」
        draw_hymn_head(draw, fonts, w, baseline - cap * 1.25, sp, ink)
    elif random.random() < 0.06:   # a chart's credit line, above the chords
        draw_credit(draw, fonts, w, baseline - cap * 1.25, sp, ink)
    if random.random() < 0.92:
        draw_staff(draw, fonts, w, staff_top, sp, ink, row_start)
    if random.random() < 0.6:
        draw_notes(draw, fonts, w, staff_top, sp, ink, baseline)

    n = random.choices([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12], weights=[5, 3, 5, 8, 12, 12, 12, 10, 9, 6, 5, 3])[0]
    chords = sample_row(n) if n else []
    if not n and random.random() < 0.6:
        # Over a piano score's lower staff: the verses' lyrics, no chords.
        f = fonts.font(fonts.pick(fonts.hangul), sp * random.uniform(1.0, 1.6))
        y, lx = max(f.size * 0.9, baseline - cap * random.uniform(0, 1.2)), sp * random.uniform(2, 10)
        while lx < w - sp * 4:
            word = hangul_words(1)
            draw.text((lx, y), word, font=f, fill=ink, anchor="ls")
            lx += f.getlength(word) + sp * random.uniform(0.3, 3)
    x = sp * (random.uniform(6, 12) if row_start else random.uniform(0.3, 4))
    if random.random() < 0.3:    # a boxed section label at the start
        x = max(x, draw_boxed(draw, fonts, sp * random.uniform(1, 4), baseline - cap * random.uniform(-0.3, 0.8),
                              sp, ink) + sp)
    if random.random() < 0.3:    # a bar number over the clef
        f = fonts.font(fonts.pick(fonts.letters, italic=random.random() < 0.5), sp * random.uniform(0.9, 1.4))
        number = str(random.randint(2, 99))
        bx = sp * random.uniform(0.0, 2)
        # Often just under the chords' line, and sometimes on it: an italic
        # 「17」 there was read as 「C7」 (2026-11-09).
        by = h - sp * random.uniform(0.2, 1.0) if random.random() < 0.5 else baseline - cap * random.uniform(-0.4, 0.2)
        draw.text((bx, by), number, font=f, fill=ink, anchor="ls")
        x = max(x, bx + f.getlength(number) + sp * random.uniform(0.8, 2))
    if random.random() < 0.15 and fonts.music() is not None:   # a tempo: 「♩= 65」
        f = fonts.font(fonts.pick(fonts.letters), sp * random.uniform(1.0, 1.5))
        # Above the chords, or on their line before the first: 「♩= 65」
        # there was read as 「G E」 (2026-11-09).
        inline = random.random() < 0.5
        y = baseline - cap * (random.uniform(-0.1, 0.2) if inline else random.uniform(1.4, 2.2))
        tx = sp * random.uniform(1, 8)
        text = random.choice(["= %d", "=%d", " = %d"]) % random.randint(60, 140)
        if y > sp:
            draw.text((tx, y), "\ueca5", font=fonts.font(fonts.music(), sp * 4), fill=ink, anchor="ls")
            draw.text((tx + sp * 1.4, y), text, font=f, fill=ink, anchor="ls")
            if inline:
                x = max(x, tx + sp * 1.4 + f.getlength(text) + sp * random.uniform(1, 4))
    shown = []
    in_run = False
    decoys = random.random() < DECOY
    last_right = 0.0
    total = len(chords)
    span = w - x - sp * 3
    for i, chord in enumerate(chords):
        if x > w - cap * 3:
            break
        jitter = random.uniform(-0.3, 0.3) * cap
        # Measured first, drawn only if it fits: a chord cut off at the
        # strip's edge with its whole name as the label teaches a lie.
        state = random.getstate()
        right = draw_chord(img, Measure(), fonts, style, chord, x, baseline + jitter * 0.1, ink)
        random.setstate(state)
        if right > w - sp * 0.3:
            break
        draw_chord(img, draw, fonts, style, chord, x, baseline + jitter * 0.1, chord_ink)
        shown.append(chord)
        if random.random() < 0.1:
            draw_stray(draw, x, right, baseline + jitter * 0.1, cap, sp, ink)
        if chord.startswith("(") and not chord.endswith(")"):
            in_run = True
        if in_run and not chord.endswith(")") and random.random() < 0.5:
            # 「(A♭, E♭)」: a comma between choices — no chord.
            f = fonts.font(style.face, style.size)
            draw.text((right + cap * 0.02, baseline), ",", font=f, fill=chord_ink, anchor="ls")
            right += f.getlength(",")
        if chord.endswith(")"):
            in_run = False
        if random.random() < 0.03 and fonts.music() is not None:
            # A fermata over the bar, under the chord or over it — clear of
            # it: at this size the glyph stands 1.7 spacings tall.
            fy = baseline + sp * 2.0 if staff_top - baseline > sp * 2.4 and random.random() < 0.5 \
                else baseline - cap * 1.1
            draw.text((x + cap * 0.1, fy), "\ue4c0", font=fonts.font(fonts.music(), sp * 2.5), fill=ink, anchor="ls")
        if random.random() < 0.04:
            # An ending's bracket begins at this chord: its 「2.」 at the
            # chord's own height, just before or after it — read as 「C2」
            # until the model had seen one (2026-11-09).
            f = fonts.font(fonts.pick(fonts.letters), cap * random.uniform(0.6, 0.9))
            number = random.choice(["1.", "2.", "3.", "1.2.", "2.3."])
            nx = x - f.getlength(number) - cap * random.uniform(0.15, 0.5) if random.random() < 0.5 \
                else right + cap * random.uniform(0.1, 0.3)
            if 0 < nx and nx + f.getlength(number) < w:
                draw.text((nx, baseline - cap * random.uniform(0.0, 0.6)), number, font=f, fill=ink, anchor="ls")
                top = baseline - cap * random.uniform(1.1, 1.5)
                draw.line([(nx - cap * 0.2, top), (min(w, nx + cap * 6), top)], fill=ink, width=max(1, int(sp * 0.1)))
                draw.line([(nx - cap * 0.2, top), (nx - cap * 0.2, baseline)], fill=ink, width=max(1, int(sp * 0.1)))
                right = max(right, nx + f.getlength(number))   # the next chord starts clear of it
        # Two chords in a bar sit close; a chord a bar can be far. Touching
        # (「FsusF」) happens, rarely.
        gap = random.choices([cap * random.uniform(0.0, 0.25), cap * random.uniform(0.5, 1.5),
                              span / max(1, total) * random.uniform(0.4, 1.4)], weights=[0.03, 0.35, 0.62])[0]
        if decoys and not split_chord(chord)[3] and not chord.startswith("/") and random.random() < 0.5:
            draw_decoy(draw, fonts, x, right, baseline + jitter * 0.1, cap, sp, ink,
                       min(gap, w - right) - cap * 0.2, last_right)
        last_right = right
        x = right + gap
    if random.random() < 0.08 and w > sp * 30:
        x0 = random.uniform(w * 0.3, w * 0.8)
        draw_volta(draw, fonts, x0, min(w, x0 + sp * random.uniform(10, 30)),
                   max(1, baseline - cap - sp * random.uniform(0.5, 1.2)), sp, ink)
    if random.random() < 0.05:   # 「x2」, 「rit.」 — words, not chords
        f = fonts.font(fonts.pick(fonts.letters), cap * 0.8)
        draw.text((w - sp * random.uniform(3, 8), baseline), random.choice(["x2", "x3", "rit.", "Fine", "D.S."]),
                  font=f, fill=ink, anchor="ls")
    if random.random() < 0.05:   # a pen mark in the margin
        pen = random.randint(60, 160)
        cx, cy = random.uniform(0, w), random.uniform(0, full)
        draw.arc([cx, cy - sp * 2, cx + sp * 2, cy + sp * 3], random.randint(0, 180), 360, fill=pen,
                 width=max(2, int(sp * 0.25)))
    return degrade(img, sp, max(ink, chord_ink)), " ".join(shown)


def degrade(img, sp, lightest=70):
    """A printing, a scan, a phone photo, a JPEG. lightest: the palest ink
    that carries a chord, which a black-and-white printing must keep."""
    if random.random() < 0.5:   # pale ink blurs away sooner: less of it
        img = img.filter(ImageFilter.GaussianBlur(random.uniform(0.2, 1.2 if lightest <= 100 else 0.6) * sp / 15))
    if random.random() < 0.2:
        noise = Image.effect_noise(img.size, random.uniform(5, 25))
        img = Image.blend(img, noise.convert("L"), random.uniform(0.05, 0.2))
    if random.random() < 0.15:
        img = img.rotate(random.uniform(-0.6, 0.6), resample=Image.BILINEAR, fillcolor=img.getpixel((0, 0)))
    if random.random() < 0.06 and lightest + 25 <= 190:   # a fax-like black-and-white printing
        t = random.randint(max(110, lightest + 25), 190)
        img = img.point(lambda p: 0 if p < t else 255)
    # Down to what the chart was uploaded at — sometimes very small — then
    # to the model's height, as the app does.
    w, h = img.size
    low = random.choices([1.0, random.uniform(0.3, 0.9)], weights=[0.55, 0.45])[0]
    if low < 1.0:
        img = img.resize((max(8, int(w * low)), max(4, int(h * low))), Image.BILINEAR)
    if random.random() < 0.5:
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=random.randint(25, 92))
        img = Image.open(io.BytesIO(buf.getvalue())).convert("L")
    return to_model(img)


def to_model(img):
    """Scaled to HEIGHT high, keeping its proportions — as the app does.

    And where the app cuts it, to a pixel or two either way: its strip ends
    where its staff finder put the band and the staff, on a page scaled by
    its own interpolation, and r2's reads changed with a one-pixel shift of
    the strip — 4 to 8 chart-and-size cells of the bench moved by a chord
    or two (2026-11-09). So a row or two more or less at the top and
    bottom, a shift of under a pixel either way, the height a few percent
    off, and one of several resamplings."""
    w, h = img.size
    if random.random() < 0.85:
        paper = img.getpixel((0, 0))
        top, bottom = random.randint(-2, 2), random.randint(-2, 2)
        if top or bottom:
            out = Image.new("L", (w, max(4, h - top - bottom)), paper)
            out.paste(img, (0, -top))
            img, h = out, out.size[1]
        dx, dy = random.uniform(-1, 1), random.uniform(-1, 1)
        img = img.transform(img.size, Image.AFFINE, (1, 0, dx, 0, 1, dy), resample=Image.BILINEAR, fillcolor=paper)
        if random.random() < 0.5:
            h = max(4, round(h * random.uniform(0.97, 1.03)))
    nw = max(8, round(w * HEIGHT / h))
    resample = random.choice([Image.BILINEAR, Image.BILINEAR, Image.BICUBIC, Image.LANCZOS, Image.BOX])
    return img.resize((nw, HEIGHT), resample)


if __name__ == "__main__":
    fonts_dir, out, count = sys.argv[1], sys.argv[2], int(sys.argv[3])
    os.makedirs(out, exist_ok=True)
    fonts = Fonts(fonts_dir, os.path.join(fonts_dir, "inventory.json"))
    with open(os.path.join(out, "labels.tsv"), "w") as labels:
        for i in range(count):
            img, label = strip(fonts)
            img.save(os.path.join(out, "%05d.png" % i))
            labels.write("%05d.png\t%s\n" % (i, label))
