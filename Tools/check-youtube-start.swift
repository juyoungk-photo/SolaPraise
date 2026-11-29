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
        func expect<T: Equatable>(_ got: T, _ want: T, _ message: String) {
            if got != want { failures += 1; print("FAIL: \(message): got \(got), want \(want)") }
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
