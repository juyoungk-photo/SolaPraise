//
//  SongCatalogPanel.swift
//  SolaPraise
//
//  What the song catalog (SongCatalog) knows of one song, under its
//  별자리: its other and English titles, who wrote and translated it,
//  where a songbook or the hymnal numbers it, the keys its charts are in,
//  the scripture printed over it, the themes it is filed under, its CCLI
//  number, the teams and albums that sang it — and the songs the catalog
//  connects it to: one medley, one album, one original, one chapter, one
//  composer.
//
//  WHY: the 별자리's lines come from the team's own history and the
//  leader's tags; a song the team has sung twice has few. The catalog
//  knows the song from outside — the songbooks and the worship teams —
//  and its lines reach songs the team has not sung yet.
//
//  Shows nothing when the build has no catalog (a fresh clone) or the
//  catalog does not know the song: it adds to a screen, never empties one.
//  The same on iPhone and iPad: a block of text and rows, as wide as the
//  screen it is on.
//

import SwiftUI

struct SongCatalogPanel: View {
    let title: String
    /// The catalog's song, when the caller already knows it — the index
    /// matched it under the team's title (SongIndex.Entry.catalogID).
    var songID: String? = nil
    /// A song it connects to was tapped.
    var onOpen: (SongCatalog.Song) -> Void = { _ in }
    /// Play a video of the song: its id and the song's title.
    var onPlay: ((String, String) -> Void)? = nil
    var catalog: SongCatalog? = SongCatalog.bundled
    /// The songs the catalog connects it to, as a list here. A song's own
    /// page shows them among its other ways to look further instead.
    var showsLinks = true
    var heading = "찬양 카탈로그"

    @ObservedObject private var scores = LocalScores.shared
    /// Optional: a 「찬양 악보」 folder this device connected. Without one,
    /// nothing of it shows.
    @ObservedObject private var archive = ChartFolder.shared
    /// The archive chart being brought in, for its chip's spinner.
    @State private var bringing: String?
    /// Why the chart tapped did not come in.
    @State private var bringFailure: String?
    /// A chart from 작업실 opened on the stand.
    @State private var stand: StandChart?

    private struct StandChart: Identifiable {
        let id = UUID()
        let item: ScoreStandItem
        let title: String
    }

    var body: some View {
        if let catalog, let song = songID.flatMap(catalog.song) ?? catalog.match(title)?.song {
            content(catalog, song)
        }
    }

    private func content(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> some View {
        // Worked out only where it is shown.
        let related = showsLinks ? catalog.related(to: song, limit: 14) : []
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical").foregroundStyle(.secondary)
                Text(heading).font(.dense(.headline))
                Spacer()
                if let onPlay, let video = catalog.video(song) {
                    // Whose video, said: 「팀 영상」 read as our team's, or
                    // several teams' (user, 2026-11-19).
                    let channel = (song.albums ?? []).first { $0.video == video }?.ch
                        ?? (song.sung ?? []).first { $0.video == video }?.ch
                    // One of the catalog's videos of it: the channel's own name.
                    let team = channel.flatMap { catalog.sources[$0]?.name } ?? VideoIndex.bundled?.video(video)?.channel
                    Button { onPlay(video, song.title) } label: {
                        Label(team.map { "듣기 · \($0)" } ?? "듣기", systemImage: "play.circle")
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .font(.dense(.subheadline))
                }
            }
            facts(catalog, song)
            keys(song)
            studioCharts(catalog, song)
            if showsLinks, !related.isEmpty { links(related) }
            let pages = catalog.refs(song)
            if !pages.isEmpty {
                ChipFlow(spacing: 6) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                        SwiftUI.Link(destination: page.url) {
                            // A publisher's page is where its chart is bought.
                            Label(page.store ? "\(page.name) 악보 구매" : page.name, systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(.bordered)
                        .font(.dense(.caption))
                    }
                }
            }
            Text(sourceLine(catalog, song))
                .font(.dense(.caption2))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 작업실 악보

    /// The song's charts this device keeps in 작업실 — brought in from
    /// Files, named by the song — each a tap from the stand: no searching
    /// the web for a chart the device already has.
    ///
    /// And, where this device connected a 「찬양 악보」 folder, the charts
    /// there not brought in yet: one tap brings one in and opens it. Other
    /// keys of a chart stay in the folder — the stand transposes.
    @ViewBuilder
    private func studioCharts(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> some View {
        let charts = scores.charts(of: song, in: catalog)
        let archived = archive.entries(for: song, in: catalog)
            .filter { $0.otherKey != true && !($0.chart.map(scores.has(chart:)) ?? false) }
        if !charts.isEmpty || !archived.isEmpty {
            ChipFlow(spacing: 6) {
                ForEach(archived) { entry in
                    Button {
                        bringing = entry.id
                        Task {
                            do {
                                let item = try await archive.bringIn(entry)
                                stand = StandChart(item: scores.standItem(for: item), title: song.title)
                            } catch {
                                bringFailure = error.localizedDescription
                            }
                            bringing = nil
                        }
                    } label: {
                        Label(["보관 악보", entry.version].compactMap { $0 }.joined(separator: " · "),
                              systemImage: bringing == entry.id ? "arrow.down.circle" : "tray.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .disabled(bringing != nil)
                    .font(.dense(.subheadline))
                }
                ForEach(charts) { item in
                    Button {
                        stand = StandChart(item: scores.standItem(for: item), title: song.title)
                    } label: {
                        Label(["작업실 악보", LocalScores.versionLabel(item.title)].compactMap { $0 }
                                .joined(separator: " · "),
                              systemImage: "music.note.list")
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.dense(.subheadline))
                }
            }
            .fullScreenCover(item: $stand) { chart in
                ScoreStandView(items: [chart.item], setTitle: chart.title)
            }
            .alert("보관 악보", isPresented: Binding(get: { bringFailure != nil }, set: { if !$0 { bringFailure = nil } })) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(bringFailure ?? "")
            }
        }
    }

    // MARK: - Facts

    @ViewBuilder
    private func facts(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if SongCatalog.key(song.title) != SongCatalog.key(title) {
                row("제목", song.title)
            }
            // An English title among them is said on the 영어 row.
            let english = Set((song.english ?? []).prefix(2).map(SongCatalog.key))
            let others = (song.variants ?? []).filter { SongCatalog.key($0) != SongCatalog.key(title) && !english.contains(SongCatalog.key($0)) }
            if !others.isEmpty { row("다른 제목", others.prefix(4).joined(separator: " · ")) }
            if let english = song.english, !english.isEmpty { row("영어", english.prefix(2).joined(separator: " · ")) }
            if let credit = song.credit, credit.words != nil || credit.music != nil {
                // The hymnal's lines as printed, a tune's source included.
                if let words = credit.words { row("작사", words) }
                if let music = credit.music { row("작곡", music) }
            } else if let by = song.by, !by.isEmpty {
                row("작사·작곡", by.prefix(4).joined(separator: ", "))
            }
            if let translated = song.translated, !translated.isEmpty { row("번역", translated.joined(separator: ", ")) }
            // Where it came from before any book gathered it — as far as
            // the albums known say: the earliest of them, not surely the
            // first (old albums carry their re-release dates).
            if let origin = catalog.originLine(song) { row("가장 이른 음반", origin) }
            // A translation's: the recording its publisher lists first.
            if let known = song.knownBy, song.origin?.artist == nil { row("알려진 녹음", known) }
            let hymn = catalog.inHymnal(song) ? [] : (song.hymn.map { $0 > 0 ? ["찬송가 \($0)장"] : ["찬송가"] } ?? [])
            let books = catalog.bookLabels(song) + hymn
            if !books.isEmpty { row("찬양집", books.joined(separator: " · ")) }
            if let ccli = song.ccli { row("CCLI", String(ccli)) }
            let themes = Self.themes(song)
            if !themes.isEmpty { row("주제", themes.prefix(6).joined(separator: " · ")) }
            // What it was read to be about, said apart from what the
            // hymnal or a publisher files it under — with how the reading
            // came about, when, and what the reader took the song to say.
            if let reading = song.reading {
                // Where the lyrics were: on its chart, or under a video.
                let place = reading.how != .lyrics ? nil
                    : song.read?.chart != nil ? "악보의 가사" : song.read?.video != nil ? "영상 설명의 가사" : nil
                let trail = [reading.how.phrase, place, song.read?.medium == true ? "확신은 중간" : nil, song.read?.at]
                    .compactMap { $0 }.joined(separator: " · ")
                row("읽은 주제", ([reading.themes.joined(separator: " · "), trail] + [song.read?.note].compactMap { $0 })
                    .joined(separator: "\n"))
            }
            let passages = catalog.passageLines(song)
            if !passages.isEmpty { row("말씀", passages.prefix(3).joined(separator: "\n")) }
            let teams = catalog.teams(song)
            if !teams.isEmpty { row("부른 팀", teams.prefix(4).joined(separator: " · ")) }
            let albums = catalog.albumLabels(song) + catalog.releaseLabels(song)
            if !albums.isEmpty { row("앨범", albums.prefix(3).joined(separator: "\n")) }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.dense(.subheadline))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    /// The hymnal's topics as it prints them; of a publisher's English
    /// themes, those a worship leader plans by, in Korean. The rest —
    /// 「Mountains」「Feet」, words of the song more than themes — are left out.
    static func themes(_ song: SongCatalog.Song) -> [String] {
        var out: [String] = []
        for theme in song.themes ?? [] {
            let hangul = theme.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
            guard let label = hangul ? theme : themeNames[theme] else { continue }
            if !out.contains(label) { out.append(label) }
        }
        return out
    }

    static let themeNames: [String: String] = [
        "Adoration": "경배", "Worship": "예배", "Praise": "찬양", "Exaltation": "높임", "Glory": "영광",
        "Majesty": "위엄", "Kingship": "왕 되심", "King": "왕 되심", "Throne": "왕 되심", "Almighty": "전능",
        "Holiness": "거룩", "Love": "사랑", "Love of God": "사랑", "Grace": "은혜", "Mercy": "긍휼",
        "Compassion": "긍휼", "Faithfulness": "신실하심", "Goodness": "선하심", "Creation": "창조",
        "Creator": "창조", "Trinity": "삼위일체", "Holy Spirit": "성령", "Spirit": "성령", "Presence": "임재",
        "Cross": "십자가", "Crucifixion": "십자가", "Calvary": "십자가", "Blood": "보혈", "Atonement": "속죄",
        "Sacrifice": "희생", "Lamb": "어린양", "Lamb Of God": "어린양", "Salvation": "구원", "Savior": "구원",
        "Redemption": "구속", "Redeemer": "구속", "Forgiveness": "용서", "Resurrection": "부활",
        "Second Coming": "재림", "Heaven": "천국", "Kingdom": "하나님 나라", "Eternal": "영원",
        "Faith": "믿음", "Trust": "신뢰", "Hope": "소망", "Assurance": "확신", "Confidence": "확신",
        "Surrender": "내려놓음", "Commitment": "헌신", "Devotion": "헌신", "Offering": "헌신",
        "Humility": "겸손", "Prayer": "기도", "Intercession": "중보", "Abiding": "거함", "Rest": "안식",
        "Peace": "평안", "Quietness": "고요", "Calm": "고요", "Comfort": "위로", "Encouragement": "위로",
        "Refuge": "피난처", "Rock": "반석", "Shepherd": "목자", "Guidance": "인도하심", "Strength": "힘",
        "Power": "능력", "Victory": "승리", "Battle": "영적 전쟁", "Freedom": "자유", "Deliverance": "자유",
        "Healing": "치유", "Restoration": "회복", "Renewal": "회복", "Revival": "부흥", "Joy": "기쁨",
        "Rejoicing": "기쁨", "Celebration": "기쁨", "Gratitude": "감사", "Thankfulness": "감사",
        "Thanksgiving": "감사", "Blessing": "축복", "Benediction": "축복", "Declaration": "선포",
        "Proclamation": "선포", "Testimony": "간증", "Bible": "말씀", "Truth": "진리", "Promises": "약속",
        "Covenant": "언약", "Suffering": "고난", "Trials": "고난", "Waiting": "기다림", "Unity": "하나됨",
        "Church": "교회", "Nations": "열방", "Missions": "선교", "Communion": "성찬", "Baptism": "세례",
        "Christian Life": "신앙생활", "Advent": "대림절", "Christmas": "성탄", "Christmas Eve": "성탄",
        "Incarnation": "성탄", "Lent": "사순절", "Palm Sunday": "종려주일", "Good Friday": "고난주간",
        "Easter": "부활절", "Pentecost": "성령강림", "Funeral": "장례", "Hymn": "찬송", "Modern Hymn": "찬송"
    ]

    // MARK: - Keys and chords

    @ViewBuilder
    private func keys(_ song: SongCatalog.Song) -> some View {
        let original = song.originalKey.flatMap(SongKey.init)
        let charted = (song.keys ?? []).compactMap(SongKey.init).filter { $0 != original }
        if original != nil || !charted.isEmpty || song.harmony != nil || song.time != nil {
            ChipFlow(spacing: 6) {
                if let original { SongTag(text: "원키 \(original.name)", tint: .accentColor) }
                ForEach(Array(charted.prefix(6).enumerated()), id: \.offset) { _, key in
                    SongTag(text: "악보 \(key.name)")
                }
                if let time = song.time { SongTag(text: "\(time) 박자") }
                if let harmony = song.harmony {
                    SongTag(text: Self.level(harmony), tint: .purple)
                    ForEach(harmony.flavours.compactMap(Self.flavour), id: \.self) { SongTag(text: $0, tint: .purple) }
                }
            }
        }
    }

    /// From the chord drafts, so a guide: how many chords, how far from
    /// the plain ones.
    static func level(_ harmony: SongCatalog.Harmony) -> String {
        switch harmony.level {
        case "easy": return "쉬운 코드 \(harmony.distinct)개"
        case "rich": return "화성 풍부 \(harmony.distinct)개"
        default: return "코드 \(harmony.distinct)개"
        }
    }

    static func flavour(_ name: String) -> String? {
        switch name {
        case "sus": return "sus"
        case "maj7": return "maj7"
        case "m7": return "m7"
        case "7": return "7th"
        case "slash": return "분수코드"
        case "add": return "add"
        case "dim": return "dim"
        case "aug": return "aug"
        case "borrowed": return "차용화음"
        case "secondary": return "부속화음"
        default: return nil
        }
    }

    // MARK: - Links

    private func links(_ related: [SongCatalog.Related]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("카탈로그로 이어진 곡")
                .font(.dense(.subheadline).weight(.semibold))
                .padding(.top, 2)
            ForEach(related) { item in
                Button { onOpen(item.song) } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.song.title)
                                .font(.dense(.subheadline))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                SongTag(text: item.link.rawValue, tint: item.link.tint)
                                if !item.reason.isEmpty {
                                    Text(item.reason)
                                        .font(.dense(.caption2))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sourceLine(_ catalog: SongCatalog, _ song: SongCatalog.Song) -> String {
        let counts = catalog.chartCounts(song)
        var parts: [String] = []
        if counts.posts > 0 { parts.append("모은 악보 \(counts.posts)개") }
        if counts.books > 0 { parts.append("찬양집 \(counts.books)권") }
        // The teams whose channels have a video of it, counted from every
        // video the catalog holds for the song — the channels the catalog
        // reads, the ones a device does not follow among them: this line
        // says what the catalog has, not what this device shows. `sung`
        // was one video a channel from an older reading and knew nothing of
        // the channels read since; it is the count only where a catalog
        // was built without its videos.
        let channels = Set((song.videos ?? []).compactMap { VideoIndex.bundled?.video($0)?.channelId })
        let teams = channels.isEmpty ? (song.sung?.count ?? 0) : channels.count
        if teams > 0 { parts.append("찬양팀 \(teams)곳") }
        return (parts + ["카탈로그 \(catalog.made)"]).joined(separator: " · ")
    }
}

extension SongCatalog.Link {
    var tint: Color {
        switch self {
        case .medley: return .accentColor
        case .album: return .orange
        case .original: return .green
        case .scripture: return .brown
        case .composer: return .teal
        }
    }
}

/// A catalog song the team's index does not have — reached from a
/// catalog link — on a sheet of its own, its own links followed in place.
struct SongCatalogSheet: View {
    let title: String
    /// The catalog's song, when known — a hymn picked by number.
    var songID: String? = nil
    /// Pushed onto a song page's own stack, not a sheet of its own: no
    /// second window over the first.
    var standalone = true
    var onPlay: ((String, String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    /// The catalog songs followed from it, by id: a title two songs share
    /// would open the wrong one again.
    @State private var trail: [SongCatalog.Song] = []

    private var current: String { trail.last?.title ?? title }

    var body: some View {
        if standalone {
            NavigationStack { page }
        } else {
            page
        }
    }

    private var page: some View {
            ScrollView {
                SongCatalogPanel(title: current, songID: trail.last?.id ?? songID, onOpen: { trail.append($0) }, onPlay: onPlay)
                    .padding(.vertical, 12)
            }
            .navigationTitle(current)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !trail.isEmpty {
                        Button { trail.removeLast() } label: { Label("이전 곡", systemImage: "chevron.backward") }
                    } else if standalone {
                        Button("닫기") { dismiss() }
                    }
                }
            }
    }
}
