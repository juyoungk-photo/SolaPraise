//
//  check-title-choices.swift
//  SolaPraise
//
//  Checks that a song's name, as a person chose it on this device, is
//  kept for the part of the video the song is — and read back for that
//  part and no other.
//
//  WHY THIS EXISTS: the name was kept by the video alone. A video may
//  hold several songs, each a line of its own in a 순서; the name given
//  to a medley's second song then became the first's too, and nothing
//  said so — a wrong name looks like any other name. YouTube goes by the
//  video, the app by the song (user, 2026-11-29).
//
//  Nothing here touches UserDefaults: the rule is `SongTitleChoices.Kept`,
//  a value over the dictionary that is stored.
//
//  Run:
//      swiftc -O -o /tmp/title-choices \
//          Sources/API/YouTubeID.swift Sources/Feed/SongTitleChoices.swift \
//          Tools/check-title-choices.swift
//      /tmp/title-choices
//

import Foundation

@main
struct CheckTitleChoices {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ got: T?, _ want: T?, _ message: String) {
            if got != want { failures += 1; print("FAIL: \(message): got \(String(describing: got)), want \(String(describing: want))") }
        }
        typealias Kept = SongTitleChoices.Kept
        let medley = "AAAAAAAAAAA", single = "BBBBBBBBBBB", hyphen = "C-C_C-C_C-C"

        // What was kept before parts were: a title by the video's id.
        // It is still the whole video's name, everywhere in it.
        let old = Kept([single: "은혜"])
        expect(old.title(for: single), "은혜", "an old choice names the video")
        expect(old.title(for: single, from: 30), "은혜", "…from past its intro too")
        expect(old.title(for: single, from: 30, to: 200), "은혜", "…and a span of it")
        expect(old.partTitle(for: single, from: 30), nil, "a whole video's name is no part's own")
        expect(old.title(for: medley), nil, "another video has no name")

        // The bug this is for: the second song of a medley is named.
        var kept = Kept([:])
        kept.set("아 하나님의 은혜로", for: medley, from: 297)
        expect(kept.stored, ["\(medley)@297": "아 하나님의 은혜로"], "kept under its part")
        expect(kept.title(for: medley, from: 297), "아 하나님의 은혜로", "the second song has its name")
        expect(kept.title(for: medley, from: 298), "아 하나님의 은혜로", "by a shared link's 298 too")
        expect(kept.title(for: medley, from: 350), "아 하나님의 은혜로", "and from inside it")
        expect(kept.title(for: medley), nil, "the video played whole is not the second song")
        expect(kept.title(for: medley, to: 297), nil, "nor is the first song")
        expect(kept.title(for: medley, from: 120), nil, "nor a place inside the first")
        expect(kept.partTitle(for: medley, from: 298), "아 하나님의 은혜로", "the part's own name")
        expect(kept.partTitle(for: medley, from: nil), nil, "the first part has none")

        // Both songs named, and the medley as a whole.
        kept.set("주 내 아버지", for: medley, from: nil, to: 297)
        kept.set("주 내 아버지 + 아 하나님의 은혜로", for: medley)
        expect(kept.stored.count, 3, "three names for three things")
        expect(kept.stored["\(medley)@0-297"], "주 내 아버지", "the first song's key")
        expect(kept.title(for: medley), "주 내 아버지 + 아 하나님의 은혜로", "the whole video is the medley")
        expect(kept.title(for: medley, to: 297), "주 내 아버지", "the first song, to 4:57")
        expect(kept.title(for: medley, to: 300), "주 내 아버지", "…its end a few seconds off")
        expect(kept.title(for: medley, from: 297), "아 하나님의 은혜로", "the second, among three")
        expect(kept.title(for: medley, from: 297, to: 600), "아 하나님의 은혜로", "the second, with an end")
        expect(kept.partTitle(for: medley, from: nil, to: 297), "주 내 아버지", "the first part's own name")
        expect(kept.partTitle(for: medley, from: 297), "아 하나님의 은혜로", "the second part's own name")
        // Inside the first song, begun later: the first song, not the medley.
        expect(kept.title(for: medley, from: 120, to: 297), "주 내 아버지", "from inside the first song")
        // Every one of them is a song this device named.
        expect(Set(kept.titles), ["주 내 아버지", "아 하나님의 은혜로", "주 내 아버지 + 아 하나님의 은혜로"], "all of them")

        // One place, one name: a link's 298 and a description's 04:57.
        kept.set("아 하나님의 은혜로 (2절부터)", for: medley, from: 298)
        expect(kept.stored.count, 3, "named again is not a fourth name")
        expect(kept.stored["\(medley)@297"], nil, "the old key is gone")
        expect(kept.title(for: medley, from: 297), "아 하나님의 은혜로 (2절부터)", "the new name")

        // Forgetting one leaves the others.
        kept.set(nil, for: medley, from: 297)
        expect(kept.title(for: medley, from: 297), "주 내 아버지 + 아 하나님의 은혜로", "forgotten: the whole video's name is left")
        expect(kept.partTitle(for: medley, from: 297), nil, "…and no name of its own")
        expect(kept.title(for: medley, to: 297), "주 내 아버지", "the first song keeps its")
        kept.set("   ", for: medley)
        expect(kept.title(for: medley), "주 내 아버지", "spaces forget: from the start, the first song is what is left")
        expect(kept.title(for: medley, from: 297), nil, "…and it does not reach the second")

        // A line's span is changed: its name follows it.
        var moved = Kept([medley: "주 내 아버지"])
        moved.move(medley, from: (nil, nil), to: (nil, 297))
        expect(moved.stored, ["\(medley)@0-297": "주 내 아버지"], "the whole video became its first song")
        expect(moved.title(for: medley, from: 297), nil, "and no longer names the second")
        moved.move(medley, from: (nil, 297), to: (nil, 297))
        expect(moved.stored, ["\(medley)@0-297": "주 내 아버지"], "moved to where it is: nothing happens")
        moved.move(medley, from: (nil, 300), to: (nil, nil))
        expect(moved.stored, [medley: "주 내 아버지"], "the span taken off again, found a few seconds off")
        moved.move(single, from: (nil, nil), to: (30, nil))
        expect(moved.stored, [medley: "주 내 아버지"], "nothing kept, nothing moved")
        // A name already at the new span stays.
        var both = Kept([medley: "메들리", "\(medley)@0-297": "주 내 아버지"])
        both.move(medley, from: (nil, nil), to: (nil, 297))
        expect(both.stored, ["\(medley)@0-297": "주 내 아버지"], "the name already there is kept")

        // A span as it is kept: as the link is written.
        expect(Kept.key(medley, 0, nil), medley, "0:00 is the start")
        expect(Kept.key(medley, 298, 120), "\(medley)@298", "an end before the start is none")
        expect(Kept.key(medley, nil, 45), "\(medley)@0-45", "an end alone")
        expect(Kept.key(medley, 298, 370), "\(medley)@298-370", "a span")

        // Keys read back — an id with hyphens in it too.
        for (start, end) in [(nil, nil), (298, nil), (nil, 45), (298, 370)] as [(Int?, Int?)] {
            let part = Kept.part(of: Kept.key(hyphen, start, end))
            expect(part?.video, hyphen, "the video of a key (\(String(describing: start)), \(String(describing: end)))")
            expect(part?.start, start, "its start")
            expect(part?.end, end, "its end")
        }
        // What is not a key names nothing, and breaks nothing.
        let odd = Kept(["": "빈 키", "\(medley)@": "끝 없음", "\(medley)@x": "글자", "\(medley)@9-3": "거꾸로",
                        "\(medley)@1-2-3": "셋", "\(medley)@-5": "음수", "@297": "영상 없음"])
        expect(odd.title(for: medley), nil, "odd keys name nothing")
        expect(odd.title(for: medley, from: 297), nil, "…nowhere")
        expect(odd.title(for: ""), nil, "…not even no video")

        // The same answer every time, whatever order the dictionary gives.
        let two = Kept(["\(medley)@295": "가", "\(medley)@300": "나"])
        for _ in 0..<20 {
            expect(Kept(two.stored).title(for: medley, from: 297), "나", "of two as near, always the same one")
        }

        if failures == 0 {
            print("all title choice checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
