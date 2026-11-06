#!/usr/bin/env python3
#
#  build-bible-krv.py
#  SolaPraise
#
#  Makes Resources/bible-krv, a file for each book of 개역한글.
#
#  WHY THE TEXT IS TRUSTED: the source is thiagobodruk/bible's ko_krv.json
#  (MIT; sha256 below). It was compared chapter by chapter, all 1,189, with
#  대한성서공회's own 개역한글 pages on 2026-11-06, footnotes aside. Fifteen verses
#  differed and are set here as the Society prints them; the rest matched to
#  the letter. Its 2,461 psalms were also what the app had bundled until then.
#
#  개역한글's copyright has expired but 동일성유지권 has not: no word is changed
#  here beyond those fifteen. A verse the Society prints joined to the one before
#  (「18-19」) stays in its place in the source as 「(18절에 포함되어 있음)」, so the
#  numbering holds and a reference to it still finds something.
#
#  Run from the repository root, and Tools/run-checks.sh after:
#      curl -sL -o /tmp/ko_krv.json \\
#          https://raw.githubusercontent.com/thiagobodruk/bible/master/json/ko_krv.json
#      python3 Tools/build-bible-krv.py /tmp/ko_krv.json
#

import hashlib
import json
import os
import sys

SOURCE_SHA256 = "5b76e6372773aca94806042de7874d2ae9e1f45b581bf5d0f2b3d0fb12e93d49"
OUT = "Resources/bible-krv"

# In the source's order; the codes are ScriptureReference.bookCodes'.
BOOKS = [
    ("창세기", "Genesis", "GEN"),
    ("출애굽기", "Exodus", "EXO"),
    ("레위기", "Leviticus", "LEV"),
    ("민수기", "Numbers", "NUM"),
    ("신명기", "Deuteronomy", "DEU"),
    ("여호수아", "Joshua", "JOS"),
    ("사사기", "Judges", "JDG"),
    ("룻기", "Ruth", "RUT"),
    ("사무엘상", "1 Samuel", "1SA"),
    ("사무엘하", "2 Samuel", "2SA"),
    ("열왕기상", "1 Kings", "1KI"),
    ("열왕기하", "2 Kings", "2KI"),
    ("역대상", "1 Chronicles", "1CH"),
    ("역대하", "2 Chronicles", "2CH"),
    ("에스라", "Ezra", "EZR"),
    ("느헤미야", "Nehemiah", "NEH"),
    ("에스더", "Esther", "EST"),
    ("욥기", "Job", "JOB"),
    ("시편", "Psalms", "PSA"),
    ("잠언", "Proverbs", "PRO"),
    ("전도서", "Ecclesiastes", "ECC"),
    ("아가", "Song of Solomon", "SNG"),
    ("이사야", "Isaiah", "ISA"),
    ("예레미야", "Jeremiah", "JER"),
    ("예레미야애가", "Lamentations", "LAM"),
    ("에스겔", "Ezekiel", "EZK"),
    ("다니엘", "Daniel", "DAN"),
    ("호세아", "Hosea", "HOS"),
    ("요엘", "Joel", "JOL"),
    ("아모스", "Amos", "AMO"),
    ("오바댜", "Obadiah", "OBA"),
    ("요나", "Jonah", "JON"),
    ("미가", "Micah", "MIC"),
    ("나훔", "Nahum", "NAM"),
    ("하박국", "Habakkuk", "HAB"),
    ("스바냐", "Zephaniah", "ZEP"),
    ("학개", "Haggai", "HAG"),
    ("스가랴", "Zechariah", "ZEC"),
    ("말라기", "Malachi", "MAL"),
    ("마태복음", "Matthew", "MAT"),
    ("마가복음", "Mark", "MRK"),
    ("누가복음", "Luke", "LUK"),
    ("요한복음", "John", "JHN"),
    ("사도행전", "Acts", "ACT"),
    ("로마서", "Romans", "ROM"),
    ("고린도전서", "1 Corinthians", "1CO"),
    ("고린도후서", "2 Corinthians", "2CO"),
    ("갈라디아서", "Galatians", "GAL"),
    ("에베소서", "Ephesians", "EPH"),
    ("빌립보서", "Philippians", "PHP"),
    ("골로새서", "Colossians", "COL"),
    ("데살로니가전서", "1 Thessalonians", "1TH"),
    ("데살로니가후서", "2 Thessalonians", "2TH"),
    ("디모데전서", "1 Timothy", "1TI"),
    ("디모데후서", "2 Timothy", "2TI"),
    ("디도서", "Titus", "TIT"),
    ("빌레몬서", "Philemon", "PHM"),
    ("히브리서", "Hebrews", "HEB"),
    ("야고보서", "James", "JAS"),
    ("베드로전서", "1 Peter", "1PE"),
    ("베드로후서", "2 Peter", "2PE"),
    ("요한일서", "1 John", "1JN"),
    ("요한이서", "2 John", "2JN"),
    ("요한삼서", "3 John", "3JN"),
    ("유다서", "Jude", "JUD"),
    ("요한계시록", "Revelation", "REV"),
]

# As the Society prints them: (book, chapter, verse, text).
CORRECTIONS = [
    ("신명기", 32, 29, "그들이 지혜가 있어서 이것을 깨닫고 자기의 종말을 생각하였으면 ―"),
    ("열왕기상", 19, 16, "너는 또 님시의 아들 예후에게 기름을 부어 이스라엘 왕이 되게 하고 또 아벨므흘라 사밧의 아들 엘리사에게 기름을 부어 너를 대신하여 선지자가 되게 하라"),
    ("역대상", 15, 17, "레위 사람이 요엘의 아들 헤만과 그 형제 중 베레갸의 아들 아삽과 그 동종 므라리 자손 중에 구사야의 아들 에단을 세우고"),
    ("욥기", 29, 2, "내가 이전 달과 하나님이 나를 보호하시던 날에 지내던 것 같이 되었으면―"),
    ("욥기", 29, 4, "나의 강장하던 날과 같이 지내었으면― 그 때는 하나님의 우정이 내 장막 위에 있었으며"),
    ("시편", 72, 19, "그 영화로운 이름을 영원히 찬송할찌어다 온 땅에 그 영광이 충만할찌어다 아멘 아멘"),
    ("시편", 72, 20, "이새의 아들 다윗의 기도가 필하다"),
    ("사도행전", 19, 27, "우리의 이 영업만 천하여질 위험이 있을 뿐아니라 큰 여신 아데미의 전각도 경홀이 여김이 되고 온 아시아와 천하가 위하는 그의 위엄도 떨어질까 하노라 하더라"),
    ("창세기", 8, 5, "물이 점점 감하여 시월 곧 그 달 일일에 산들의 봉우리가 보였더라"),
    ("신명기", 15, 22, "네 성중에서 먹되 부정한 자나 정한 자가 다 같이 먹기를 노루와 사슴을 먹음 같이 할 것이요"),
    ("사사기", 6, 25, "이날 밤에 여호와께서 기드온에게 이르시되 네 아비의 수소 곧 칠년 된 둘째 수소를 취하고 네 아비에게 있는 바알의 단을 헐며 단 곁의 아세라 상을 찍고"),
    ("아모스", 4, 4, "너희는 벧엘에 가서 범죄하며 길갈에 가서 죄를 더하며 아침마다 너희 희생을, 삼일마다 너희 십일조를 드리며"),
    ("아모스", 4, 7, "또 추수하기 석달 전에 내가 너희에게 비를 멈추어 어떤 성읍에는 내리고 어떤 성읍에는 내리지 않게 하였더니 땅 한 부분은 비를 얻고 한 부분은 비를 얻지 못하여 말랐으매"),
    ("마태복음", 24, 51, "엄히 때리고 외식하는 자의 받는 율에 처하리니 거기서 슬피 울며 이를 갊이 있으리라"),
    ("사도행전", 11, 16, "내가 주의 말씀에 요한은 물로 세례 주었으나 너희는 성령으로 세례 받으리라 하신 것이 생각났노라"),
]


def main(path):
    raw = open(path, "rb").read()
    if hashlib.sha256(raw).hexdigest() != SOURCE_SHA256:
        sys.exit("The source is not the file that was compared; compare it again.")
    source = json.loads(raw.decode("utf-8-sig"))
    if len(source) != len(BOOKS):
        sys.exit("Expected 66 books.")

    fixes = {(b, c, v): t for b, c, v, t in CORRECTIONS}
    used = 0
    os.makedirs(OUT, exist_ok=True)
    for (korean, english, code), book in zip(BOOKS, source):
        chapters = []
        for c, verses in enumerate(book["chapters"], start=1):
            rows = []
            for v, text in enumerate(verses, start=1):
                fixed = fixes.get((korean, c, v))
                used += fixed is not None
                rows.append({"v": v, "t": fixed if fixed is not None else text})
            chapters.append({"chapter": c, "verses": rows})
        document = {
            "book": korean,
            "bookEnglish": english,
            "translation": "KRV",
            "translationName": "성경전서 개역한글판",
            "attribution": "성경전서 개역한글판 · 대한성서공회 (저작권 만료 2012)",
            "chapters": chapters,
        }
        with open(f"{OUT}/{code}.json", "w", encoding="utf-8") as out:
            json.dump(document, out, ensure_ascii=False, separators=(",", ":"))
    if used != len(CORRECTIONS):
        sys.exit(f"Applied {used} of {len(CORRECTIONS)} corrections.")
    print(f"{len(BOOKS)} books, {used} corrections")


if __name__ == "__main__":
    main(sys.argv[1])
