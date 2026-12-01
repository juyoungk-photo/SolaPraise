//
//  check-worship-channels.swift
//  SolaPraise
//
//  Checks the app's worship channels (WorshipChannelList): every one once,
//  with an id a channel can have; a device's channels all read for the
//  catalog, and the ones read for the catalog alone on no device; and a
//  channel taken for its songs alone giving up only the videos marked as
//  songs. The song titles here are made up.
//
//  WHY THIS EXISTS: the list is read in three places — what a device is
//  given, what the catalog's videos are read from, and what a device keeps
//  of a channel's feed — and each fails quietly. A channel listed twice is
//  seeded once and read twice. One left out of `read` is on every device
//  and in no catalog. A mark mistyped keeps nothing of a channel: an empty
//  feed, which looks like a channel that has not uploaded.
//
//  Run:
//      swiftc -O -o /tmp/worship-channels-check \
//          Sources/Feed/WorshipChannelList.swift Tools/check-worship-channels.swift
//      /tmp/worship-channels-check
//

import Foundation

@main
enum CheckWorshipChannels {
    static var failures = 0
    static func expect(_ condition: Bool, _ what: String) {
        if !condition { failures += 1; print("FAIL: \(what)") }
    }

    static func main() {
        let device = WorshipChannelList.all, read = WorshipChannelList.read
        expect(Set(read.map(\.id)).count == read.count, "every channel is listed once")
        expect(Set(read.map(\.title)).count == read.count, "and under a title of its own")
        for channel in read {
            expect(channel.id.hasPrefix("UC") && channel.id.count == 24, "「\(channel.title)」 has a channel's id: \(channel.id)")
        }
        // A handle is what a device shows when it offers the channel. One
        // read for the catalog alone may have none: YouTube's own channel
        // for an artist (「- Topic」) has no handle, no uploads list, no feed.
        for channel in device {
            expect(channel.handle.hasPrefix("@") && channel.handle.count > 1, "「\(channel.title)」 has its handle")
        }
        for channel in WorshipChannelList.catalogOnly {
            expect(channel.handle.isEmpty || (channel.handle.hasPrefix("@") && channel.handle.count > 1),
                   "「\(channel.title)」 has its handle, or none at all")
        }
        let deviceIds = Set(device.map(\.id)), readIds = Set(read.map(\.id))
        expect(deviceIds.isSubset(of: readIds), "every channel a device starts with is read for the catalog")
        let alone = WorshipChannelList.catalogOnly
        expect(!alone.isEmpty && alone.allSatisfy { !deviceIds.contains($0.id) && readIds.contains($0.id) },
               "a channel read for the catalog alone is read, and on no device")
        expect(deviceIds.contains(WorshipChannelList.pinned), "the pinned channel is one a device has")
        expect(WorshipChannelList.referred.allSatisfy { deviceIds.contains($0.id) }, "the referred channels are on a device")

        // A channel taken for its songs alone.
        let marked = read.filter { !$0.only.isEmpty }
        expect(!marked.isEmpty && marked.allSatisfy { $0.only.allSatisfy { $0.count >= 4 } },
               "a mark is long enough to mean something")
        for channel in marked {
            for mark in channel.only {
                expect(WorshipChannelList.keeps(title: "\(mark) '새벽 별 노래' (2020.01.05)", of: channel.id)
                       && WorshipChannelList.keeps(title: "새벽 별 노래 | cover \(mark.lowercased())", of: channel.id),
                       "「\(channel.title)」 keeps a video marked 「\(mark)」, however it is cased")
            }
            expect(!WorshipChannelList.keeps(title: "새벽 별 노래", of: channel.id)
                   && !WorshipChannelList.keeps(title: "예배자를 위한 강의 1편", of: channel.id)
                   && !WorshipChannelList.keeps(title: "", of: channel.id),
                   "「\(channel.title)」 gives up a video with none of its marks")
        }
        // Among the videos its marks let in, the ones that are no song.
        let excepting = read.filter { !$0.except.isEmpty }
        expect(excepting.allSatisfy { $0.except.allSatisfy { $0.count >= 3 } }, "what is left out is said in three letters or more")
        for channel in excepting {
            let mark = channel.only.first ?? ""
            for word in channel.except {
                expect(!WorshipChannelList.keeps(title: "\(mark) \(word)", of: channel.id)
                       && !WorshipChannelList.keeps(title: "\(mark) 새벽 별 노래 \(word.uppercased())", of: channel.id),
                       "「\(channel.title)」 gives up a video that says 「\(word)」, marked or not, however it is cased")
            }
            expect(WorshipChannelList.keeps(title: "\(mark) 새벽 별 노래 | Morning Star Song", of: channel.id),
                   "「\(channel.title)」 keeps a marked song that says none of them")
        }
        if let whole = read.first(where: { $0.only.isEmpty && $0.except.isEmpty }) {
            expect(WorshipChannelList.keeps(title: "무엇이든", of: whole.id) && WorshipChannelList.keeps(title: "", of: whole.id),
                   "a channel taken whole keeps every video")
        }
        expect(WorshipChannelList.keeps(title: "무엇이든", of: "UCnotOnTheList0000000000")
               && WorshipChannelList.keeps(title: "무엇이든", of: nil),
               "a channel someone added themselves, and a video of no known channel, are kept whole")

        if failures == 0 {
            print("all worship channel checks passed (\(device.count) on a device, \(read.count) read)")
        } else {
            print("\(failures) failure(s)")
            exit(1)
        }
    }
}
