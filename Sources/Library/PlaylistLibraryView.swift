//
//  PlaylistLibraryView.swift
//  SolaPraise
//
//  Your real YouTube playlists, read live from the API. Never a local copy —
//  what you see here is what the YouTube app shows.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct PlaylistLibraryView: View {
    /// 작업실 listed here: when it has no tab of its own (iPhone with 예배).
    var showsStudio = false

    @EnvironmentObject private var auth: GoogleAuthManager
    @Environment(\.quotaLedger) private var quota: QuotaLedger!   // for clients only — see Unobserved
    @EnvironmentObject private var planning: PlanningAuth

    @Environment(\.modelContext) private var modelContext
    @StateObject private var sharedFeed = FeedStore()
    @State private var listLocked = SharedChannelList.isLocked
    @State private var showSettings = false
    @State private var showAddChannel = false

    /// Channels kept here rather than in a purpose feed — 교제 content like
    /// 코너스톤TV or 아현이네TV that is worth having but shouldn't dilute
    /// 말씀 or 찬양.
    @Query(sort: [SortDescriptor(\Channel.sortOrder), SortDescriptor(\Channel.addedAt)])
    private var allChannels: [Channel]

    private var shelfChannels: [Channel] {
        allChannels.filter { $0.purposeRaw == Purpose.fellowship.rawValue }
    }

    @Query(sort: [SortDescriptor(\SavedSong.createdAt, order: .reverse)])
    private var savedSongs: [SavedSong]

    @EnvironmentObject private var analyzer: AudioFileAnalyzer
    @State private var showImporter = false
    @State private var analyzedSong: SavedSong?
    @State private var isSigningIn = false

    var body: some View {
        NavigationStack {
            // One list, always. Only 재생목록 needs the account, so only
            // that section carries the sign-in offer — 작업실 analyses files
            // on this device and must not disappear with the login state.
            list
            .bottomChrome()
            .navigationTitle("보관함")
            // Inline on both. On iPadOS 26 a LARGE title splits the
            // navigation bar into two rows and the system puts the tab bar
            // back in the upper one — visible despite .toolbar(.hidden,
            // for: .tabBar) — so the iPad showed the system bar at the top
            // and ours at the bottom at the same time. Every other tab was
            // already inline, which is why only these two did it.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("설정")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showAddChannel) {
                AddChannelView(defaultPurpose: .fellowship)
            }
            .navigationDestination(item: $analyzedSong) { song in
                LeadSheetView(song: song)
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.audio, .mp3, .wav, .mpeg4Audio],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                runAnalysis(on: url)
            }
            // Reads the church's list once, so a locked one is noticed here.
            .task {
                let client = AppServices.client(auth: auth, quota: quota)
                await sharedFeed.refresh(purpose: .fellowship, context: modelContext, client: client)
                listLocked = SharedChannelList.isLocked
            }
        }
    }

    private var list: some View {
        List {
            // The church's list is sealed and this device has no password
            // yet: ask here, where 관심 채널 starts, not only on one channel's
            // page — a member who never opened that page saw nothing and
            // was never asked.
            if listLocked {
                Section {
                    ChurchPasswordCard {
                        let client = AppServices.client(auth: auth, quota: quota)
                        await sharedFeed.refresh(purpose: .fellowship, context: modelContext, client: client)
                        listLocked = SharedChannelList.isLocked
                    } isStillLocked: { SharedChannelList.isLocked }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }

            if !shelfChannels.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(shelfChannels) { channel in
                                NavigationLink {
                                    ChannelDetailView(channel: channel)
                                } label: {
                                    channelChip(channel)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 0))
                } header: {
                    HStack {
                        Text("관심 채널")
                        Spacer()
                        Button { showAddChannel = true } label: {
                            Label("추가", systemImage: "plus")
                                .font(.dense(.caption))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                } footer: {
                    Text("공개 영상과 재생목록은 로그인 없이 보입니다(일부 공개는 교회 공유 폴더의 「관심 채널」 시트에 링크가 있으면 모두에게 보입니다). 교회 교제 채널이나 즐겨 보는 채널을 둡니다 — 말씀·찬양 피드와는 따로입니다.")
                }
            }

            if shelfChannels.isEmpty {
                Section {
                    Button { showAddChannel = true } label: {
                        Label("채널 추가", systemImage: "person.2.badge.plus")
                    }
                } footer: {
                    Text("교회 교제 채널이나 내 채널을 보관함에 둘 수 있습니다.")
                }
            }

            // A build that carries the team's sheet hides 예배 until someone
            // signs in — the roster is matched by account — and an absent
            // tab says nothing about why. Say it here.
            if TeamSheetSource.current != nil, !auth.isSignedIn {
                Section {
                    Button { showSettings = true } label: {
                        Label("로그인하고 예배 탭 열기", systemImage: "calendar.badge.clock")
                    }
                } footer: {
                    Text("「예배」 탭은 찬양팀을 위한 곳입니다 — 주일 콘티와 순서, 곡별 악보, 사인업. 설정 › 계정에서 팀 명단에 있는 Google 계정으로 로그인하면 나타납니다. 명단에 없는 계정이면 그 탭에서 안내합니다. 악보 보기·조옮김·PDF 공유는 로그인 없이 「작업실」에서 할 수 있습니다.")
                }
            }

            if TeamSheetSource.current == nil {
                Section {
                    Button { showSettings = true } label: {
                        Label("팀 시트 연결하기", systemImage: "calendar.badge.plus")
                    }
                } footer: {
                    // The 예배 준비 tab appears only once a sheet is
                    // connected, and a tab that is simply absent explains
                    // nothing about why.
                    Text("팀 시트를 연결하면 「예배 준비」 탭이 생깁니다. 주일 콘티, 파트, 사인업을 팀과 함께 봅니다.")
                }
            }

            // Signed in or not: it is this device's own record.
            Section {
                NavigationLink {
                    PlayHistoryView()
                } label: {
                    Label("재생 기록", systemImage: "clock.arrow.circlepath")
                }
            }

            // Only where 작업실 has no tab of its own — see showsStudioTab.
            if showsStudio {
            Section {
                NavigationLink {
                    StudioView()
                } label: {
                    Label("작업실 · 악보", systemImage: "recordingtape")
                }

                ForEach(savedSongs.prefix(5)) { song in
                    NavigationLink {
                        LeadSheetView(song: song)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).lineLimit(1)
                            HStack(spacing: 6) {
                                if let key = song.detectedKey { Text(key) }
                                if song.hasLyrics { Text("· 가사") }
                            }
                            .font(.dense(.caption))
                            .foregroundStyle(.secondary)
                        }
                    }
                    // Purely local, so no undo bar: a detection run is cheap
                    // to repeat and nothing leaves the device.
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            delete(song)
                        } label: {
                            Label("삭제", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            delete(song)
                        } label: { Label("악보 삭제", systemImage: "trash") }
                    }
                }
            } header: {
                Text("작업실")
            } footer: {
                Text("내가 가진 오디오 파일(예배 실황 녹음 등)에서 코드를 분석합니다. 유튜브 오디오는 분석할 수 없습니다.")
            }
            }

            // One row, opened to see the list: shown whole here, a long
            // list of playlists pushed everything else in 보관함 down, and
            // was read from YouTube each time the tab opened.
            Section {
                if auth.isSignedIn {
                    NavigationLink {
                        MyPlaylistsView()
                    } label: {
                        Label("내 YouTube 재생목록", systemImage: "list.and.film")
                    }
                } else {
                    signInRow
                }
            } header: {
                // Whose playlists these are, as the 예배 tab says whose
                // sheet it writes: with several Google accounts, the row
                // alone does not say.
                HStack {
                    Text("YouTube")
                    Spacer()
                    if auth.isSignedIn {
                        AccountTag(use: .youtube).textCase(nil)
                        // Another of your accounts' playlists, without a
                        // trip to 설정.
                        Button("변경") { Task { await auth.switchAccount() } }
                            .font(.dense(.caption))
                            .buttonStyle(.borderless)
                            .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    /// 보관함's playlists are the one thing in the app that genuinely needs
    /// the account: the app's key can read all of YouTube, but it cannot be
    /// asked whose playlists these are. So the offer lives in that section
    /// alone, as a row, instead of standing in for the whole tab.
    private var signInRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("내 YouTube 재생목록을 보고 편집하려면 YouTube 계정이 필요합니다.")
                .font(.dense(.subheadline))
                .foregroundStyle(.secondary)
            AccountSignInButton(role: .youtube, prominent: true) { await auth.signIn() }
        }
        .padding(.vertical, 4)
    }

    private func channelChip(_ channel: Channel) -> some View {
        HStack(spacing: 7) {
            if let url = channel.thumbnailURL {
                CachedAsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Circle().fill(Color.secondary.opacity(0.3))
                }
                .frame(width: 22, height: 22)
                .clipShape(Circle())
            } else if !(channel.shortTitle.unicodeScalars.first?.properties.isEmojiPresentation ?? false) {
                // A name that opens with its own emoji — 「📺 Cornerstone TV」
                // — needs no generic icon beside it.
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
            }
            Text(channel.shortTitle)
                .font(.dense(.caption).weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color(.secondarySystemBackground)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    private func delete(_ song: SavedSong) {
        modelContext.delete(song)
        try? modelContext.save()
    }

    /// Analyses a user-owned audio file and stores the result as a lead sheet.
    /// Hands the file to the app-level analyser and returns immediately. The
    /// job outlives this screen, so switching tabs no longer cancels it.
    private func runAnalysis(on url: URL) {
        let title = url.deletingPathExtension().lastPathComponent
        analyzer.start(url: url, title: title, context: modelContext)
    }

}

// MARK: - My playlists

/// 내 YouTube 재생목록, opened from its row in 보관함: read when opened,
/// not each time the tab is.
private struct MyPlaylistsView: View {
    @EnvironmentObject private var auth: GoogleAuthManager
    @Environment(\.quotaLedger) private var quota: QuotaLedger!
    @StateObject private var state = LoadState<[YTPlaylist]>()

    var body: some View {
        List {
            if state.isLoading && state.value == nil {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("불러오는 중…")
                }
                .font(.dense(.subheadline))
                .foregroundStyle(.secondary)
            } else if let message = state.errorMessage, state.value == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.dense(.subheadline))
                        .foregroundStyle(.secondary)
                    Button("다시 시도") { Task { await load() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.vertical, 2)
            } else if state.value?.isEmpty ?? false {
                Text("YouTube에서 만든 재생목록이 여기에 보입니다.")
                    .font(.dense(.subheadline))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.value ?? []) { playlist in
                    NavigationLink {
                        PlaylistDetailView(playlist: playlist)
                    } label: {
                        PlaylistRow(playlist: playlist)
                    }
                }
            }
        }
        .listStyle(.plain)
        .bottomChrome()
        .navigationTitle("내 YouTube 재생목록")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { AccountTag(use: .youtube) }
        }
        .refreshable { await load() }
        .task { if state.value == nil { await load() } }
        // 「변경」 or signing out elsewhere: the list is the old account's.
        .onChange(of: auth.email) { _, _ in
            state.value = nil
            Task { await load() }
        }
    }

    private func load() async {
        guard auth.isSignedIn else { return }
        let client = AppServices.client(auth: auth, quota: quota)
        await state.run { try await client.myPlaylists() }
    }
}

// MARK: - Row

private struct PlaylistRow: View {
    let playlist: YTPlaylist

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(url: playlist.thumbnailURL, width: 88, height: 50)

            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.title)
                    .font(.dense(.body))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text("^[\(playlist.itemCount) video](inflect: true)")
                    Text("·")
                    Label(playlist.privacy.label, systemImage: playlist.privacy.symbolName)
                        .labelStyle(.titleAndIcon)
                }
                .font(.dense(.caption))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - States

struct ErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("불러오지 못했습니다", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("다시 시도", action: retry)
                .buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Thumbnail

struct Thumbnail: View {
    let url: URL?
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        CachedAsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: .fill)
            default:
                Rectangle().fill(.quaternary)
                    .overlay {
                        Image(systemName: "play.rectangle")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
