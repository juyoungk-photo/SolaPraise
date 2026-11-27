//
//  CatalogScopeView.swift
//  SolaPraise
//
//  「카탈로그에 담긴 것」: what the 찬양 catalog holds, source by source —
//  the hymnal, each songbook with its numbers and how much of its own list
//  is here, the worship teams' albums, the lists of classics — and where
//  each list was read. And last the channels whose videos are in it
//  (VideoIndex): every song video of each, which 「듣기」 plays whatever
//  channels a device has.
//
//  WHY: the user (2026-11-23) wanted people to understand the catalog's
//  reach: it is not every song in the world, but a chosen set, grown the
//  way a hymnal is, from published lists. And a songbook is not where a
//  song comes from — 「그 당시 많이 불려지는 노래들로 묶여진 묶음집」 — it
//  is a lens, and the way to a chart by its number; where a song came from
//  is the album it first appeared on and who wrote it. The screen says so.
//

import SwiftUI

struct CatalogScopeView: View {
    let catalog: SongCatalog

    @Environment(\.dismiss) private var dismiss

    /// One source as the screen shows it.
    struct Row: Identifiable {
        let id: String
        let name: String
        let detail: String?
        let reach: String
        let from: [String]
        let note: String?
    }

    struct Group: Identifiable {
        let id: String
        let title: String
        let about: String
        let rows: [Row]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(catalog.songs.count.formatted())곡")
                            .font(.dense(.title2).weight(.semibold))
                        Text("이 카탈로그는 세상의 모든 찬양이 아니라, 아래의 찬송가·찬양집·예배 앨범·목록에 실린 곡을 모은 것입니다. 목록을 한 권, 한 장씩 통째로 더해 갑니다.")
                            .font(.dense(.subheadline))
                        Text("찬양집은 그 시대에 많이 불린 곡의 묶음이고, 번호로 악보를 찾는 길입니다. 곡이 어디서 왔는지는 처음 실린 앨범과 지은 사람이 말해 줍니다.")
                            .font(.dense(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                ForEach(Self.groups(catalog)) { group in
                    Section {
                        ForEach(group.rows) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.name).font(.dense(.body).weight(.medium))
                                    Spacer(minLength: 8)
                                    Text(row.reach).font(.dense(.footnote)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                if let detail = row.detail {
                                    Text(detail).font(.dense(.footnote)).foregroundStyle(.secondary)
                                }
                                if let note = row.note {
                                    Text(note).font(.dense(.caption)).foregroundStyle(.secondary)
                                }
                                ForEach(row.from, id: \.self) { from in
                                    if let url = URL(string: from), url.scheme?.hasPrefix("http") == true {
                                        Link(destination: url) {
                                            Text("목록: \(url.host() ?? from)").font(.dense(.caption))
                                        }
                                    } else {
                                        Text("목록: \(from)").font(.dense(.caption)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text(group.title)
                    } footer: {
                        Text(group.about)
                    }
                }
            }
            .navigationTitle("카탈로그에 담긴 것")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }

    // MARK: - What each source holds

    /// Songs of each source, and the numbers each numbered source has.
    static func reach(_ catalog: SongCatalog) -> (songs: [String: Int], numbers: [String: Set<Int>]) {
        var songs: [String: Set<String>] = [:]
        var numbers: [String: Set<Int>] = [:]
        for song in catalog.songs {
            for place in song.books ?? [] {
                songs[place.book, default: []].insert(song.id)
                if let no = place.no { numbers[place.book, default: []].insert(no) }
            }
            for chart in song.charts { songs[chart.src, default: []].insert(song.id) }
            for album in song.albums ?? [] { songs[album.ch, default: []].insert(song.id) }
            for sung in song.sung ?? [] { songs[sung.ch, default: []].insert(song.id) }
            for ref in song.refs ?? [] { songs[ref.src, default: []].insert(song.id) }
            for release in song.releases ?? [] { songs[release.src, default: []].insert(song.id) }
        }
        return (songs.mapValues(\.count), numbers)
    }

    static func groups(_ catalog: SongCatalog) -> [Group] {
        let (songs, numbers) = reach(catalog)
        func row(_ source: SongCatalog.Source) -> Row {
            // Not `year`: for a book that is about when its songs were
            // sung (the 시대 axis's guess), not when it was printed — the
            // edition says that.
            let detail = [source.publisher, source.edition].compactMap { $0 }.joined(separator: " · ")
            let have = songs[source.id] ?? 0
            var reach = "\(have.formatted())곡"
            if let count = source.count {
                // A numbered list: how many of its own numbers are here.
                let numbered = numbers[source.id]?.count ?? have
                reach = "\(count.formatted())곡 중 \(min(numbered, count).formatted())"
            }
            let numbersLine = source.numbers.map { "번호 \($0)" }
            return Row(id: source.id, name: source.name,
                       detail: [detail.isEmpty ? nil : detail, numbersLine].compactMap { $0 }.joined(separator: " · ").nonEmpty,
                       reach: reach, from: source.from ?? [], note: source.note)
        }
        let all = catalog.sources.values.sorted { a, b in
            let x = songs[a.id] ?? 0, y = songs[b.id] ?? 0
            return x != y ? x > y : a.id < b.id
        }
        func pick(_ test: (SongCatalog.Source) -> Bool) -> [Row] { all.filter(test).map(row) }
        let groups = [
            Group(id: "hymnal", title: "찬송가", about: "교단이 함께 쓰는 찬송가의 장 번호.",
                  rows: pick(\.isHymnal)),
            Group(id: "book", title: "찬양집", about: "그 시대에 많이 불린 곡의 묶음. 번호로 악보를 찾습니다.",
                  rows: pick(\.isBook)),
            Group(id: "albums", title: "예배 앨범", about: "곡이 처음 나온 곳. 워십팀의 앨범과 채널.",
                  rows: pick(\.isDiscography)),
            Group(id: "canon", title: "세대를 넘어 불리는 곡", about: "찬송가 밖에서 오래 사랑받아 온 곡의 목록.",
                  rows: pick { $0.kind == "canon" }),
            Group(id: "other", title: "그 밖의 출처", about: "악보 블로그와 악보 출판사 — 곡을 알게 된 곳.",
                  rows: pick { !$0.isHymnal && !$0.isBook && !$0.isDiscography && $0.kind != "canon" }),
        ]
        return groups.filter { !$0.rows.isEmpty } + [videos(VideoIndex.bundled)].compactMap { $0 }
    }

    /// The channels whose videos the catalog holds: how many songs of each
    /// and how many videos — by the channel, since that is how they were
    /// read; the songs are the catalog's, counted above.
    static func videos(_ index: VideoIndex?) -> Group? {
        guard let index, !index.videos.isEmpty else { return nil }
        var count: [String: Int] = [:], names: [String: String] = [:]
        for video in index.videos {
            count[video.channelId, default: 0] += 1
            names[video.channelId] = video.channel
        }
        var songs: [String: Int] = [:]
        for song in index.songs {
            for channel in Set(song.videos.map { index.videos[$0].channelId }) { songs[channel, default: 0] += 1 }
        }
        let rows = count.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { channel, videos in
            Row(id: "videos:" + channel, name: names[channel] ?? channel, detail: nil,
                reach: "\((songs[channel] ?? 0).formatted())곡 · 영상 \(videos.formatted())개", from: [], note: nil)
        }
        let read = index.made.isEmpty ? "" : " \(index.made)에 읽었습니다."
        return Group(id: "videos", title: "채널의 영상",
                     about: "워십팀 채널이 올린 곡 영상 \(index.videos.count.formatted())개. 채널을 등록하지 않아도 곡의 「듣기」에 나옵니다. 카탈로그가 아는 곡과 두 팀 이상이 부른 곡만 담습니다.\(read)",
                     rows: rows)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
