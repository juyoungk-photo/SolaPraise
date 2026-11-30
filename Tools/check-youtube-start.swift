//
//  check-youtube-start.swift
//  SolaPraise
//
//  Checks that the place a YouTube link begins — the `t` of a link shared
//  from part-way through a video — is read in every shape it is written,
//  that the video is still found beside it, and that the link the app
//  writes for a 순서 reads back to the same place.
//
//  WHY THIS EXISTS: a place read wrong plays the right video from the
//  wrong moment, and one not read at all plays it from the start — both
//  look like a song that simply plays. A song recommended for a service
//  often comes as a link into the middle of a long recording.
//
//  Run:
//      swiftc -O -o /tmp/youtube-start \
//          Sources/API/YouTubeID.swift Tools/check-youtube-start.swift
//      /tmp/youtube-start
//

import Foundation

@main
struct CheckYouTubeStart {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ got: T?, _ want: T?, _ message: String) {
            if got != want { failures += 1; print("FAIL: \(message): got \(String(describing: got)), want \(String(describing: want))") }
        }

        // The link as it is shared from the app, part-way through.
        let shared = "https://youtu.be/AAAAAAAAAAA?si=abcdefgh_ijklmno&t=298"
        expect(YouTubeID.start(shared), 298, "youtu.be with si and t")
        expect(YouTubeID.parse(shared), "AAAAAAAAAAA", "the video beside a t")

        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA&t=298s"), 298, "seconds with s")
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA&t=4m58s"), 298, "minutes and seconds")
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA&t=1h2m3s"), 3723, "hours")
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA&t=2m"), 120, "minutes alone")
        expect(YouTubeID.start("https://www.youtube.com/watch?t=75&v=AAAAAAAAAAA"), 75, "t before v")
        expect(YouTubeID.start("https://www.youtube.com/embed/AAAAAAAAAAA?start=90"), 90, "embed's start")
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA#t=1m5s"), 65, "after #")
        expect(YouTubeID.start("  https://youtu.be/AAAAAAAAAAA?t=12  "), 12, "spaces around")
        expect(YouTubeID.start("https://www.youtube.com/live/AAAAAAAAAAA?t=3600"), 3600, "a live link")

        // No place, or none that can be read: the start, never a guess.
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA"), nil, "no t")
        expect(YouTubeID.start("https://youtu.be/AAAAAAAAAAA?t=0"), nil, "t=0 is the start")
        expect(YouTubeID.start("https://youtu.be/AAAAAAAAAAA?t=soon"), nil, "not a time")
        expect(YouTubeID.start("https://youtu.be/AAAAAAAAAAA?t=4x"), nil, "an unknown unit")
        expect(YouTubeID.start("https://youtu.be/AAAAAAAAAAA?t="), nil, "an empty t")
        expect(YouTubeID.start("https://example.com/page?t=298"), nil, "not a YouTube link")
        expect(YouTubeID.start("AAAAAAAAAAA"), nil, "a bare id")
        // A list's own t is not asked for here, but a video in a list keeps its place.
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA&list=PLxxxx&t=41s"), 41, "in a playlist")

        // What the app writes into a 순서 reads back to the same place.
        for seconds in [1, 59, 298, 3723] {
            let written = YouTubeID.watchURL("AAAAAAAAAAA", start: seconds)?.absoluteString ?? ""
            expect(YouTubeID.start(written), seconds, "written and read back (\(seconds))")
            expect(YouTubeID.parse(written), "AAAAAAAAAAA", "the video of a written link (\(seconds))")
        }
        expect(YouTubeID.watchURL("AAAAAAAAAAA", start: nil)?.absoluteString,
               "https://www.youtube.com/watch?v=AAAAAAAAAAA", "no place: the plain link")
        expect(YouTubeID.watchURL("AAAAAAAAAAA", start: 0)?.absoluteString,
               "https://www.youtube.com/watch?v=AAAAAAAAAAA", "zero: the plain link")

        // Where it stops — not common, and only after where it begins.
        expect(YouTubeID.end("https://www.youtube.com/watch?v=AAAAAAAAAAA&t=298s&end=370"), 370, "end after t")
        expect(YouTubeID.start("https://www.youtube.com/watch?v=AAAAAAAAAAA&t=298s&end=370"), 298, "t beside an end")
        expect(YouTubeID.end("https://www.youtube.com/embed/AAAAAAAAAAA?start=90&end=2m30s"), 150, "embed's end, as a clock")
        expect(YouTubeID.end("https://youtu.be/AAAAAAAAAAA?end=45"), 45, "an end alone")
        expect(YouTubeID.end("https://youtu.be/AAAAAAAAAAA?t=298"), nil, "no end")
        expect(YouTubeID.end("https://youtu.be/AAAAAAAAAAA?t=298&end=298"), nil, "an end at the start is none")
        expect(YouTubeID.end("https://youtu.be/AAAAAAAAAAA?t=298&end=120"), nil, "an end before the start is none")
        expect(YouTubeID.end("https://example.com/page?end=45"), nil, "not a YouTube link's end")
        let span = YouTubeID.watchURL("AAAAAAAAAAA", start: 298, end: 370)?.absoluteString ?? ""
        expect(YouTubeID.start(span), 298, "a written span's start")
        expect(YouTubeID.end(span), 370, "a written span's end")
        expect(YouTubeID.parse(span), "AAAAAAAAAAA", "a written span's video")
        let endOnly = YouTubeID.watchURL("AAAAAAAAAAA", start: nil, end: 45)?.absoluteString ?? ""
        expect(YouTubeID.start(endOnly), nil, "an end alone written: no start")
        expect(YouTubeID.end(endOnly), 45, "an end alone written and read back")
        expect(YouTubeID.watchURL("AAAAAAAAAAA", start: 298, end: 100)?.absoluteString,
               "https://www.youtube.com/watch?v=AAAAAAAAAAA&t=298s", "an end before the start is not written")
        expect(YouTubeID.spanText(start: 298, end: nil), "4:58부터", "a start, said")
        expect(YouTubeID.spanText(start: 298, end: 370), "4:58–6:10", "a span, said")
        expect(YouTubeID.spanText(start: nil, end: 45), "0:45까지", "an end alone, said")
        expect(YouTubeID.spanText(start: nil, end: nil), nil, "the whole video: nothing to say")
        expect(YouTubeID.spanText(start: 0, end: nil), nil, "zero is the whole video")

        // Parts of one video: two songs of a medley are two parts, and a
        // line with no span is the whole of it.
        expect(YouTubeID.samePart(298, 297), true, "a link's 298 and a list's 04:57")
        expect(YouTubeID.samePart(nil, 0), true, "no start is the start")
        expect(YouTubeID.samePart(nil, 8), true, "a few seconds in is still the start")
        expect(YouTubeID.samePart(nil, 297), false, "the second song is not the first")
        expect(YouTubeID.samePart(297, 750), false, "nor the third the second")
        // The whole video has every place in it.
        expect(YouTubeID.part(from: nil, to: nil, covers: 298), true, "the whole video covers the second song")
        expect(YouTubeID.part(from: nil, to: nil, covers: nil), true, "…and its own start")
        // The first song, to 4:57.
        expect(YouTubeID.part(from: nil, to: 297, covers: nil), true, "the first song is the first song")
        expect(YouTubeID.part(from: nil, to: 297, covers: 120), true, "from inside it")
        expect(YouTubeID.part(from: nil, to: 297, covers: 297), false, "the second song is not in the first")
        expect(YouTubeID.part(from: nil, to: 297, covers: 298), false, "…by a shared link either")
        expect(YouTubeID.part(from: nil, to: 297, covers: 292), false, "…nor a moment before it")
        // The second, from 4:57 on.
        expect(YouTubeID.part(from: 297, to: nil, covers: 298), true, "the second song is the second")
        expect(YouTubeID.part(from: 297, to: nil, covers: 292), true, "a link a moment before it")
        expect(YouTubeID.part(from: 297, to: nil, covers: 350), true, "from inside the second")
        expect(YouTubeID.part(from: 297, to: nil, covers: nil), false, "the first song is not in the second")
        expect(YouTubeID.part(from: 297, to: 600, covers: 750), false, "past its end")
        // A song begun after its intro is the same song.
        expect(YouTubeID.part(from: nil, to: nil, covers: 30), true, "past the intro of a whole video")

        // As a person types it, in 곡 정보.
        expect(YouTubeID.typedClock("4:58"), 298, "typed minutes and seconds")
        expect(YouTubeID.typedClock(" 4:58 "), 298, "typed with spaces")
        expect(YouTubeID.typedClock("1:02:03"), 3723, "typed hours")
        expect(YouTubeID.typedClock("0:05"), 5, "typed under a minute")
        expect(YouTubeID.typedClock("298"), 298, "typed seconds alone")
        expect(YouTubeID.typedClock("4m58s"), 298, "typed as a link says it")
        expect(YouTubeID.typedClock(""), nil, "nothing typed")
        expect(YouTubeID.typedClock("4:75"), nil, "seventy-five seconds is a slip")
        expect(YouTubeID.typedClock("4:"), nil, "half typed")
        expect(YouTubeID.typedClock("1:2:3:4"), nil, "too many parts")
        expect(YouTubeID.typedClock("4:5a"), nil, "a letter in it")
        expect(YouTubeID.typedClock("-4:58"), nil, "a minus")
        expect(YouTubeID.typedClock(YouTubeID.clockText(3723)), 3723, "what is shown reads back")
        expect(YouTubeID.typedClock(YouTubeID.clockText(298)), 298, "what is shown reads back (minutes)")

        // As a person reads it.
        expect(YouTubeID.clockText(298), "4:58", "minutes")
        expect(YouTubeID.clockText(5), "0:05", "under a minute")
        expect(YouTubeID.clockText(3723), "1:02:03", "hours")

        if failures == 0 {
            print("all youtube start checks passed")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
