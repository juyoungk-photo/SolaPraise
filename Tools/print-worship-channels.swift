//
//  print-worship-channels.swift
//  SolaPraise
//
//  The app's worship channels (WorshipChannelList) as the TSV the upload
//  collector takes — `channelId<TAB>title` a line — so the catalog's
//  videos are read from the very channels the app starts with, and the
//  ones it lists for the catalog alone (WorshipChannelList.read), not from
//  a second list.
//
//  Run:
//      swiftc -O -o /tmp/worship-channels \
//          Sources/Feed/WorshipChannelList.swift Tools/print-worship-channels.swift
//      /tmp/worship-channels > worship-channels.tsv
//

import Foundation

@main
enum PrintWorshipChannels {
    static func main() {
        for channel in WorshipChannelList.read { print("\(channel.id)\t\(channel.title)") }
    }
}
