//
//  check-set-list-span.swift
//  SolaPraise
//
//  Checks that a line of the 찬양 순서 a channel writes in its description
//  becomes a song of its own: where it stops (where the next begins), and
//  which line a marked part of the video — a link's `t`, 「여기부터」 — is.
//
//  WHY THIS EXISTS: the line names the song that goes into 담아 둔 곡 and
//  a 콘티. Read to the wrong line, a medley's second song is kept under
//  the first's title and nothing looks wrong: it plays, from the right
//  place, with the wrong name on the sheet.
//
//  Run:
//      swiftc -O -o /tmp/set-list-span \
//          Sources/Chords/WorshipSetParser.swift Tools/check-set-list-span.swift
//      /tmp/set-list-span
//

import Foundation

@main
struct CheckSetListSpan {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ got: T?, _ want: T?, _ message: String) {
            if got != want { failures += 1; print("FAIL: \(message): got \(String(describing: got)), want \(String(describing: want))") }
        }

        // Two songs in one video, the list under credits and links — the
        // shape a recommended link came in.
        let medley = WorshipSetParser.parse("""
            월드비전과 함께한 투어에서 고백한 찬양입니다.

            :: Credit
            Worship Leader 아무개
            Instagram: https://www.instagram.com/example/

            00:00 주 내 아버지
            04:57 아 하나님의 은혜로

            #주내아버지
            """)
        expect(medley.map(\.title), ["주 내 아버지", "아 하나님의 은혜로"], "the two lines, and no other")
        expect(medley.map { Int($0.start) }, [0, 297], "their times")
        func line(_ start: Int?, _ end: Int?, in items: [WorshipSetItem] = medley) -> String? {
            WorshipSetParser.item(from: start, to: end, in: items)?.title
        }

        expect(WorshipSetParser.end(of: medley[0], in: medley), 297, "the first stops where the second begins")
        expect(WorshipSetParser.end(of: medley[1], in: medley), nil, "the last runs to the end")

        // Nothing marked: the video is the whole set, no one line.
        expect(line(nil, nil), nil, "no mark")
        // A link shared from the second song: t=298 for a line's 04:57.
        expect(line(298, nil), "아 하나님의 은혜로", "a link into the second song")
        expect(line(297, nil), "아 하나님의 은혜로", "the line's own time")
        expect(line(293, nil), "아 하나님의 은혜로", "a moment before it")
        expect(line(280, nil), "주 내 아버지", "well before it: still the first")
        expect(line(350, nil), "아 하나님의 은혜로", "from inside the second")
        expect(line(120, nil), "주 내 아버지", "from inside the first")
        // 「이 곡만」 on the first line: no start (0:00), the end at the next.
        expect(line(nil, 297), "주 내 아버지", "the first line's own span")
        expect(line(nil, 200), "주 내 아버지", "an end inside the first")
        expect(line(60, 297), "주 내 아버지", "part of the first")
        expect(line(298, 380), "아 하나님의 은혜로", "part of the second")
        // A span over both songs is neither.
        expect(line(nil, 380), nil, "an end past the next line: not one song")
        expect(line(60, 320), nil, "from the first into the second")

        // A service: songs with keys, then the sermon — a song ends where
        // the sermon begins, and a mark before the first line is no line.
        let service = WorshipSetParser.parse("""
            03:15 - 1. 나는 예배자입니다 I'm a Worshipper | E
            10:15 - 2. 신령과 진정으로 | E
            16:40 말씀
            1:02:03 주님 다시 오실 때까지 | G
            """)
        expect(service.count, 4, "four lines")
        expect(line(100, nil, in: service), nil, "before the first line")
        expect(line(3 * 60 + 15, nil, in: service), "나는 예배자입니다 I'm a Worshipper", "the first song")
        expect(WorshipSetParser.item(from: 615, to: nil, in: service)?.key, "E", "the key the line gives")
        expect(WorshipSetParser.end(of: service[1], in: service), 1000, "a song ends where the sermon begins")
        expect(WorshipSetParser.end(of: service[2], in: service), 3723, "past an hour")
        expect(line(3723, nil, in: service), "주님 다시 오실 때까지", "the song after the sermon")
        expect(line(615, 1000, in: service), "신령과 진정으로", "a line's own span, to the second")

        // Lines out of order are read by their times, not their place.
        let shuffled = [service[2], service[0], service[3], service[1]]
        expect(WorshipSetParser.end(of: service[0], in: shuffled), 615, "the next by time")
        expect(line(700, nil, in: shuffled), "신령과 진정으로", "the line by time")

        // No list: nothing to be a line of.
        expect(line(298, nil, in: []), nil, "no list")

        if failures == 0 {
            print("all set list span checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
