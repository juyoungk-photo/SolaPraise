//
//  check-song-form.swift
//  SolaPraise
//
//  Checks that 진행 is read the ways a leader writes it on the sheet and
//  written back into the Notes cell without losing what else is there —
//  the 헌금송 mark, who prays, a memo.
//
//  WHY THIS EXISTS: the Notes cell is shared, written by hand and by the
//  app. A misread 진행 is shown on every player's stand; a write that
//  drops the 헌금기도 name loses it for the whole team. Both fail
//  silently.
//
//  Run:
//      swiftc -O -o /tmp/songform \
//          Sources/Team/SongForm.swift Sources/Team/OfferingNote.swift \
//          Tools/check-song-form.swift
//      /tmp/songform
//

import Foundation

@main
struct CheckSongForm {
    static var failures = 0

    static func expect(_ got: String?, _ want: String?, _ label: String) {
        let ok = got == want
        print("\(ok ? "✓" : "✗") \(label)\(ok ? "" : " — got \(got ?? "nil"), want \(want ?? "nil")")")
        if !ok { failures += 1 }
    }

    static func main() {
        // Reading, the ways it is written.
        expect(SongForm.parse("I V1 C V2 C B C C O")?.text, "I V1 C V2 C B C C O", "letters as the app writes them")
        expect(SongForm.parse("전주 1절 후렴 2절 후렴 브릿지 후렴 후주")?.text, "I V1 C V2 C B C O", "Korean names")
        expect(SongForm.parse("후렴 2절")?.text, "C V2", "「2절」 after 후렴 is verse 2, not chorus 2")
        expect(SongForm.parse("Intro, Verse 1, Pre-Chorus, Chorus x2, Bridge, Outro")?.text,
               "I V1 PC C×2 B O", "English words, commas, x2")
        expect(SongForm.parse("V1-C-V2-C×3")?.text, "V1 C V2 C×3", "dashes and ×3")
        expect(SongForm.parse("v1 c b c tag")?.text, "V1 C B C T", "lower case and tag")
        expect(SongForm.parse("간주 후 후렴")?.text, "IT C", "a word between parts is skipped")
        expect(SongForm.parse("반복 없음")?.text, nil, "nothing that reads as a part")

        // A leader's own words on the parts (user, 2026-11-04).
        expect(SongForm.parse("I(8마디) V(도돌이) PC C | I(8마디, key 그대로) V(도돌이) PC×2 C×2 T×2")?.text,
               "I(8마디) V(도돌이) PC C | I(8마디, key 그대로) V(도돌이) PC×2 C×2 T×2", "notes, repeats and a second round, kept as written")
        expect(SongForm.parse("C x2")?.played.joined(separator: " "), "C C", "C×2 is played twice")
        expect(SongForm.parse("V (도돌이) – PreC – C x2 – Tag x2")?.text, "V(도돌이) PC C×2 T×2",
               "as written on the chart: PreC is the pre-chorus, not pre and C")
        expect(SongForm.parse("C(ending 크게)")?.text, "C(ending 크게)", "a word in a note is not read as a part")
        expect(SongForm.parse("| V1 C")?.text, "V1 C", "a round mark before any part is dropped")
        expect(SongForm.cleanNote("크게 · 다같이\n(박수)"), "크게, 다같이 박수", "a note keeps no 「·」, line break or bracket")
        let noted = SongForm.notes(SongForm.parse("I(8마디) V1 C×2"), in: "헌신찬양")
        expect(noted, "헌신찬양 · 진행: I(8마디) V1 C×2", "written with its notes")
        expect(SongForm.read(notes: noted).form?.text, "I(8마디) V1 C×2", "and read back whole")
        expect(SongForm.parse("I(8마디)")?.parts.first?.spoken, "전주, 8마디", "spoken with its note")

        // The Notes cell.
        let offering = "헌금송 · 헌금기도: 홍길동 형제님"
        let withForm = SongForm.notes(SongForm(parts: ["V1", "C", "B", "C"]), in: offering)
        expect(withForm, "헌금송 · 헌금기도: 홍길동 형제님 · 진행: V1 C B C", "written after the 헌금송 mark")
        expect(OfferingNote.parse(notes: withForm).prayer, "홍길동 형제님", "the prayer still reads with a 진행 after it")
        expect(SongForm.read(notes: withForm).form?.text, "V1 C B C", "and the 진행 reads back")
        expect(SongForm.notes(SongForm(parts: ["C", "C"]), in: withForm),
               "헌금송 · 헌금기도: 홍길동 형제님 · 진행: C C", "a new 진행 replaces the old, not added")
        expect(SongForm.notes(nil, in: withForm), offering, "cleared: the rest stays")
        expect(SongForm.notes(nil, in: "진행: V1 C"), nil, "cleared and nothing else: an empty cell")
        expect(SongForm.read(notes: "드럼 조용히\n진행 1절 후렴 후렴").form?.text, "V1 C C", "typed by hand on its own line, no colon")
        expect(SongForm.read(notes: "드럼 조용히\n진행 1절 후렴 후렴").rest, "드럼 조용히", "the memo beside it is kept")
        expect(SongForm.read(notes: "진행이 빠름").form?.text, nil, "a memo that starts with 진행 but holds no parts stays a memo")
        expect(SongForm.read(notes: "진행이 빠름").rest, "진행이 빠름", "…and is kept as written")
        // A role change keeps the 진행 (the role's notes come from the rest).
        let moved = SongRole.dedication.notes(from: withForm)
        expect(SongForm.read(notes: moved).form?.text, "V1 C B C", "made 헌신찬양: the 진행 stays")

        expect(SongForm.name(of: "V2"), "2절", "V2 is 2절")
        expect(SongForm.name(of: "PC"), "프리코러스", "PC is 프리코러스")

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
