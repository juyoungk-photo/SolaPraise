//
//  SettingsView.swift
//  SolaPraise
//
//  Channels, today's API budget, the team sheet, the account.
//
//  Kept in the app's own language. Half of this screen was still in English
//  — "Today", "API budget", "Sign out" — on a screen every other word of
//  which is Korean, and one footer still promised a feature that shipped.
//

import SwiftUI
import SwiftData

struct SettingsView: View {
    @AppStorage(DarkPages.key) private var darkPages = false
    @AppStorage(ScoreStandView.betaKey) private var chartBeta = false
    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var quota: QuotaLedger
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: [SortDescriptor(\Channel.sortOrder), SortDescriptor(\Channel.addedAt)])
    private var channels: [Channel]

    @State private var addingFor: Purpose?
    @State private var musicSheetName = MusicSheetFolder.name
    @State private var musicSheetProblem = MusicSheetFolder.problem
    @AppStorage("app.appearance") private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage(PlayerCoordinator.autoPictureInPictureKey) private var autoPictureInPicture = true
    @AppStorage("reading.opensOnLaunch") private var opensReadingOnLaunch = false
    @State private var notificationsOn = ReadingSettings.notificationsEnabled
    @State private var esvKey = ReadingSettings.esvAPIKey ?? ""
    @State private var apiBibleKey = ReadingSettings.apiBibleKey ?? ""
    @State private var extraVersion = ReadingSettings.extraVersion
    @State private var availableVersions: [APIBibleClient.Version] = []
    @State private var isLoadingVersions = false
    @State private var versionsError: String?
    @State private var teamSheetInput = ReadingSettings.teamSheetId ?? ""
    @State private var contiFolderInput = UserDefaults.standard.string(forKey: "conti.folderId") ?? ""
    @EnvironmentObject private var team: TeamStore
    @EnvironmentObject private var planning: PlanningAuth
    @EnvironmentObject private var channelManager: ChannelManagerAuth
    @EnvironmentObject private var churchYouTube: ChurchYouTubeAuth
    @State private var hasChurchPassword = SharedChannelList.password != nil
    @StateObject private var feed = FeedStore()
    @StateObject private var archive = ServiceArchive()
    @AppStorage(TeamNotifications.enabledKey) private var teamNotifications = false
    @AppStorage(MacSupport.scaleKey) private var macScale = MacSupport.defaultScale
    @State private var refreshNote: String?
    @State private var editingName = false
    @State private var channelEditing: EditMode = .inactive
    @State private var archiveLink = ""
    @State private var archiveLinked = ServiceArchive.linkedId
    @State private var archiveNote: String?
    @State private var nameDraft = ""
    @State private var nameNote: String?
    @State private var nameBusy = false
    @State private var notifyTime: Date = {
        var c = DateComponents()
        c.hour = ReadingSettings.notifyHour
        c.minute = ReadingSettings.notifyMinute
        return Calendar.current.date(from: c) ?? Date()
    }()

    /// One short page of groups, each opening its own — it had grown into
    /// one list of nineteen sections, personal choices, the leader's
    /// one-time setup and API keys in a single scroll (user, 2026-11-02).
    /// Who the person is to the team first; then what is used every day;
    /// then listening; then the team; then the app.
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { page("계정") { accountSection } } label: { accountSummary }
                }

                Section("매일") {
                    morningRow
                    NavigationLink { page("시편 읽기") { readingSection; extraTranslationSection } } label: {
                        LabeledContent {
                            Text(notificationsOn ? notifyTime.formatted(date: .omitted, time: .shortened) : "")
                        } label: {
                            Label("시편 읽기", systemImage: "book")
                        }
                    }
                }

                Section("듣기") {
                    NavigationLink { channelsPage } label: {
                        LabeledContent {
                            Text("\(channels.count)개")
                        } label: {
                            Label("채널", systemImage: "rectangle.stack.badge.play")
                        }
                    }
                    NavigationLink { page("재생") { playerSection; feedFilterSection } } label: {
                        Label("재생", systemImage: "play.circle")
                    }
                    Picker(selection: $appearanceRaw) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    } label: {
                        Label("화면", systemImage: "circle.lefthalf.filled")
                    }
                }

                Section("찬양팀") {
                    teamNotificationToggle
                    NavigationLink { page("팀 재생목록") { teamPlaylistsSection; studioSection } } label: {
                        Label("팀 재생목록", systemImage: "music.note.list")
                    }
                    NavigationLink { page("악보") { scoreSection; musicSheetSection } } label: {
                        Label("악보", systemImage: "doc.richtext")
                    }
                    NavigationLink { page("팀 시트") { teamSheetSection } } label: {
                        LabeledContent {
                            Text(TeamSheetSource.current == nil ? "연결 안 됨" : "연결됨")
                        } label: {
                            Label("팀 시트", systemImage: "tablecells")
                        }
                    }
                }

                // On a Mac only: an iPad or iPhone has no such setting to make,
                // since only a Mac draws the app at 77% (MacSupport).
                if MacSupport.isMac {
                    Section("이 Mac") {
                        Picker(selection: $macScale) {
                            ForEach(MacSupport.scales, id: \.self) { scale in
                                Text("\(Int((scale * 100).rounded()))%").tag(scale)
                            }
                        } label: {
                            Label("화면 크기", systemImage: "textformat.size")
                        }
                    }
                }

                Section("정보") {
                    NavigationLink { page("오늘 사용량") { todaySection } } label: {
                        LabeledContent {
                            Text("\(Int((quota.fractionUsed * 100).rounded()))%")
                        } label: {
                            Label("YouTube 사용량", systemImage: "gauge.with.dots.needle.33percent")
                        }
                    }
                    aboutRows
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { dismiss() }
                }
            }
            .sheet(item: $addingFor) { purpose in
                AddChannelView(defaultPurpose: purpose)
            }
        }
    }

    /// A page of 설정: its sections in a form of their own.
    private func page<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        Form { content() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Who the person is to the team — the Signup 계정's name and address —
    /// at the top, opening the accounts.
    private var accountSummary: some View {
        let email = team.actingEmail(auth: auth, planning: planning)
        let name = email.flatMap { team.rosterName(for: $0) }
        return HStack(spacing: 12) {
            if let avatar = auth.avatarURL, auth.isSignedIn {
                CachedAsyncImage(url: avatar) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 40, height: 40)
                .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? (email == nil ? "로그인하지 않음" : "계정"))
                    .font(.headline)
                Text(email.map { "Signup · \($0)" } ?? "응답하거나 재생목록을 고치려면 로그인하세요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
    }

    /// The channels, how they refresh, and the church's own channel.
    private var channelsPage: some View {
        page("채널") {
            ForEach(Purpose.allCases) { purpose in
                channelSection(for: purpose)
            }
            refreshSection
            churchChannelSection
        }
        .environment(\.editMode, $channelEditing)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(channelEditing.isEditing ? "완료" : "편집") {
                    withAnimation { channelEditing = channelEditing.isEditing ? .inactive : .active }
                }
            }
        }
    }

    // MARK: - Channels

    private func channelSection(for purpose: Purpose) -> some View {
        let items = channels.filter { $0.purposeRaw == purpose.rawValue }

        return Section {
            ForEach(items) { channel in
                ChannelRow(
                    channel: channel,
                    onTogglePin: { togglePin(channel, in: purpose) }
                )
            }
            .onDelete { offsets in
                for index in offsets { modelContext.delete(items[index]) }
                try? modelContext.save()
            }
            .onMove { offsets, destination in
                var reordered = items
                reordered.move(fromOffsets: offsets, toOffset: destination)
                // Rewrite sortOrder so the new arrangement survives relaunch.
                for (index, channel) in reordered.enumerated() {
                    channel.sortOrder = index
                }
                try? modelContext.save()
            }

            Button {
                addingFor = purpose
            } label: {
                Label("채널 추가", systemImage: "plus")
            }
        } header: {
            Label(purpose.title, systemImage: purpose.symbolName)
        } footer: {
            if purpose == .word && !items.isEmpty {
                Text("핀으로 표시한 채널의 최신 영상이 말씀 탭 맨 위 큰 카드가 됩니다. 오른쪽 위 「편집」으로 순서를 바꿉니다.")
            }
        }
    }

    /// Exactly one channel per purpose may be pinned — tapping a new one
    /// releases the old.
    private func togglePin(_ channel: Channel, in purpose: Purpose) {
        let wasPinned = channel.isPinned
        for other in channels where other.purposeRaw == purpose.rawValue {
            other.isPinned = false
        }
        channel.isPinned = !wasPinned
        try? modelContext.save()
    }

    // MARK: - Player

    /// The morning alarm: the one setting people come back to change.
    private var morningRow: some View {
        NavigationLink {
            MorningAlarmSettingsView()
        } label: {
            LabeledContent {
                Text(MorningAlarm.isEnabled ? MorningAlarmSettingsView.summary() : "꺼짐")
            } label: {
                Label("아침 알람", systemImage: "alarm")
            }
        }
    }

    private var playerSection: some View {
        Section {
            Toggle("앱을 나가면 PiP로 계속 재생", isOn: $autoPictureInPicture)
        } header: {
            Text("플레이어")
        } footer: {
            Text("재생 중에 홈 화면으로 나가면 영상이 작은 창(PiP)으로 계속됩니다. 끄면 앱을 나갈 때 일시정지합니다 — YouTube 약관상 영상 없이 소리만 틀 수는 없습니다.")
        }
    }

    @AppStorage(FeedFilter.noticesKey) private var skipsNotices = true
    @AppStorage(FeedFilter.originalsKey) private var prefersOriginals = true

    /// Everything feeds and 찬양 search change, in plain sight.
    private var feedFilterSection: some View {
        Section {
            Toggle(isOn: $skipsNotices) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("안내·공지·예고편 건너뛰기")
                    Text("제목에 " + FeedFilter.noticeWords.map { "「\($0)」" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $prefersOriginals) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shorts는 원본으로")
                    Text("\(FeedFilter.shortsSeconds)초 이하나 #shorts — 같은 채널의 같은 곡 원본이 있으면 그것을, 없으면 Shorts 그대로")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("피드·찬양 검색")
        } footer: {
            Text("피드의 다음 곡 목록과 찬양 검색 결과에만 쓰입니다 — 이것 말고 빼는 것은 없습니다. 직접 누른 영상, 재생목록, 콘티는 언제나 있는 그대로 재생합니다.")
        }
    }

    /// 배정 · 응답 알림, on the first page: the team setting most people
    /// want, and it asks for permission the moment it is turned on.
    private var teamNotificationToggle: some View {
        Toggle(isOn: Binding(
            get: { teamNotifications },
            set: { on in
                teamNotifications = on
                // Asked when turned on: the moment the person wants it.
                if on { Task { if !(await ReadingNotifications.requestAuthorization()) { teamNotifications = false } } }
            })) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("배정 · 응답 알림")
                    Text("새로 배정된 파트, 이번 주 아직 응답하지 않은 예배")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "bell.badge")
            }
        }
    }

    /// Where 콘티 go out to.
    private var teamPlaylistsSection: some View {
        Section {
            NavigationLink {
                TeamPlaylistSettingsView()
            } label: {
                LabeledContent {
                    Text(TeamPlaylist.title)
                } label: {
                    Label("팀 콘티 재생목록", systemImage: "music.note.list")
                }
            }
        } footer: {
            Text("예배의 「재생목록으로 내보내기」가 콘티를 넣는 곳입니다. 공동 작업자로 들어가 있는 YouTube 계정으로 씁니다.")
        }
    }

    /// How a chart looks on this device, and what is printed with it.
    @ViewBuilder
    private var scoreSection: some View {
        Section {
            Toggle(isOn: $darkPages) {
                Label("악보 어둡게 보기 (베타)", systemImage: "moon")
            }
            if darkPages {
                DarkPagesPanel()
            }
        } footer: {
            Text("검은 바탕에 흰 음표 · 가사로 — 화면에서만, PDF와 인쇄는 그대로입니다.")
        }
        Section {
            Toggle(isOn: $chartBeta) {
                Label("코드표 보기 (베타)", systemImage: "music.note.list")
            }
        } footer: {
            Text("악보 위에 「악보 · 코드표」 전환이 나옵니다. 악보를 읽어 코드와 가사만 다시 그린 것이라, 줄 나누기와 띄어쓰기가 아직 틀릴 수 있습니다.")
        }
        Section {
            NavigationLink {
                OfferingCallSettingsView()
            } label: {
                Label("헌금 안내 문구", systemImage: "gift")
            }
        } footer: {
            Text("헌금송 악보와 콘티 PDF에 헌금기도자와 함께 들어갑니다.")
        }
    }

    // MARK: - Reading

    @ViewBuilder
    private var readingSection: some View {
        Section {
            Toggle("앱을 열면 오늘의 시편 먼저", isOn: $opensReadingOnLaunch)
            Toggle("시편 읽기 알림", isOn: Binding(
                get: { notificationsOn },
                set: { newValue in
                    notificationsOn = newValue
                    ReadingSettings.notificationsEnabled = newValue
                    Task {
                        if newValue {
                            let granted = await ReadingNotifications.requestAuthorization()
                            if granted {
                                await ReadingNotifications.schedule()
                            } else {
                                // Permission refused at the system level —
                                // don't leave a toggle claiming it's on.
                                notificationsOn = false
                                ReadingSettings.notificationsEnabled = false
                            }
                        } else {
                            ReadingNotifications.cancel()
                        }
                    }
                }
            ))

            if notificationsOn {
                DatePicker(
                    "알림 시간",
                    selection: Binding(
                        get: { notifyTime },
                        set: { newValue in
                            notifyTime = newValue
                            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                            ReadingSettings.notifyHour = parts.hour ?? 6
                            ReadingSettings.notifyMinute = parts.minute ?? 30
                            Task { await ReadingNotifications.schedule() }
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
            }

            SecureField("ESV API key", text: Binding(
                get: { esvKey },
                set: { esvKey = $0; ReadingSettings.esvAPIKey = $0 }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Link("api.esv.org에서 무료 키 만들기",
                 destination: URL(string: "https://api.esv.org/account/create-application/")!)
                .font(.footnote)
        } header: {
            Text("읽기")
        } footer: {
            Text("한글은 개역한글(저작권 만료) 66권이 앱에 포함되어 오프라인에서도 열립니다. 개역개정과 새번역은 말씀 화면의 버튼으로 대한성서공회 사이트에서 읽습니다. 영문 ESV는 Crossway API로 불러오며 무료 키가 필요합니다. 비상업용 — 유료도 광고도 없는 앱에만 허용되며, 이 앱은 해당됩니다. 한 번에 500절, 저장도 500절까지이고, 본문을 보여주는 화면마다 저작권 표기와 esv.org 링크가 함께 나옵니다.")
        }

    }

    // MARK: - Team sheet

    /// Where 예배 준비 gets its data, and the only thing the leader has to
    /// set up for the team.
    @ViewBuilder
    private var teamSheetSection: some View {
        Section {
            TextField("Google Sheets 주소 붙여넣기", text: $teamSheetInput, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.footnote)

            HStack {
                if let id = TeamAccess.sheetId(from: teamSheetInput), !teamSheetInput.isEmpty {
                    Text(id).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else if !teamSheetInput.isEmpty {
                    Text("시트 주소를 알아볼 수 없습니다")
                        .font(.caption2).foregroundStyle(.orange)
                }
                Spacer()
                Button("저장") {
                    ReadingSettings.teamSheetId = TeamAccess.sheetId(from: teamSheetInput)
                    Task {
                        team.configure(auth: auth, planning: planning)
                        if let id = ReadingSettings.teamSheetId {
                            await team.load(sheetId: id)
                        }
                    }
                }
                .font(.caption)
                .disabled(TeamAccess.sheetId(from: teamSheetInput) == nil)
            }

            if TeamSheetSource.current != nil {
                Button("연결 해제", role: .destructive) {
                    ReadingSettings.teamSheetId = nil
                    teamSheetInput = ""
                }
                .font(.caption)
            }

            if auth.isSignedIn {
                Button {
                    Task {
                        _ = await auth.requestScopes(
                            ["https://www.googleapis.com/auth/spreadsheets"]
                        )
                        if let id = TeamSheetSource.current { await team.load(sheetId: id) }
                    }
                } label: {
                    Label("시트 권한 다시 요청", systemImage: "lock.rotation")
                }
                .font(.caption)

                Button {
                    Task {
                        auth.signOut()
                        await auth.signIn()
                        if let id = TeamSheetSource.current { await team.load(sheetId: id) }
                    }
                } label: {
                    Label("로그아웃 후 다시 로그인", systemImage: "arrow.clockwise")
                }
                .font(.caption)
            }

            if TeamSheetSource.current != nil, auth.isSignedIn || planning.isSignedIn {
                NavigationLink {
                    MembersView()
                } label: {
                    Label("팀원 명단", systemImage: "person.2")
                }
            }

            // The church's 콘티 folder, read by link — see ContiFolder.
            VStack(alignment: .leading, spacing: 6) {
                Label("콘티 폴더 (공유 드라이브)", systemImage: "folder.badge.person.crop")
                TextField("폴더 링크 붙여넣기", text: $contiFolderInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote)
                    .onSubmit {
                        UserDefaults.standard.set(ContiFolder.folderId(fromLink: contiFolderInput), forKey: "conti.folderId")
                        Task { await team.loadContiFolder() }
                    }
                Text(ContiFolder.folderId == nil
                     ? "날짜로 시작하는 콘티 PDF(예: 20261011 주일예배 찬양 v2.pdf)를 이 폴더에 두면, 예배 준비의 그 날짜에 버전별로 나타납니다."
                     : "콘티 \(team.contiFiles.count)개를 읽었습니다." + (team.contiFolderProblem.map { " " + $0 } ?? ""))
                    .font(.caption2)
                    .foregroundStyle(team.contiFolderProblem == nil ? Color.secondary : Color.orange)
                Text("준비하는 동안의 순서와 악보는 팀 시트에 그대로 쓰이고, 멤버에게는 「준비 중」으로 보입니다. 「콘티 v1 올리기」를 누르면 그때의 곡·악보·키·코드 교정이 기록되어 멤버 앱의 전체 악보가 그 콘티로 열립니다. PDF는 인쇄하거나 앱 없이 볼 사람, 그림까지 보낼 때만 따로 만듭니다. 폴더의 파일과 앱에서 올린 콘티는 버전 번호를 함께 씁니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // Appears once the first 악보 has been uploaded from this device,
            // which is when the folder exists.
            if let folder = DriveClient.folderURL {
                Link(destination: folder) {
                    Label("드라이브의 「\(DriveClient.folderName)」 폴더", systemImage: "folder")
                }
                Text("이 폴더를 교회 공유 드라이브로 한 번 옮겨 두면, 앞으로 올리는 악보도 그곳에 저장되어 교회 자료로 남습니다. 옮겨도 이미 올린 링크는 그대로 열립니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // The tab's absence used to be unexplained, and the thing that
            // explains it lives behind the tab.
            if TeamSheetSource.current == nil {
                Text("「예배」 탭: 팀 시트를 연결하면 나타납니다.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !auth.isSignedIn, !planning.isSignedIn {
                Text("「예배」 탭: 로그인 없이 읽기 전용으로 보입니다. 응답하려면 맨 위 「Signup 계정」에서 로그인하세요.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let message = team.errorMessage {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("팀 시트")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                // The one address that matters, stated plainly.
                //
                // The sheet is commonly owned by the church's account while
                // the app is signed in personally, and the app holds only one
                // account — so this is the address that must be able to read
                // and write the sheet, and the one that belongs on Members.
                // Leaving it implicit meant sharing with the wrong address and
                // wondering why nothing changed.
                if let email = team.actingEmail(auth: auth, planning: planning) {
                    (Text("Signup 계정: ").foregroundStyle(.secondary)
                     + Text(email).bold()
                     + Text(team.actingKind(auth: auth, planning: planning).map { " (\($0.role.name))" } ?? "").foregroundStyle(.secondary))
                        .font(.caption)
                } else {
                    Text("로그인하지 않아 읽기만 합니다.").font(.caption)
                }
                Text("시트가 누구 소유라도 상관없습니다. 위 주소가 그 시트를 편집할 수 있으면 됩니다. 로그인한 계정 중 Members 탭에 적힌 주소가 Signup 계정이 됩니다 — 맨 위 「Signup 계정」.")
                Text("Schedule · Roles · Songs · 응답 탭을 읽고, Members 탭에는 앱에 로그인하는 주소를 적습니다. Members 탭이 없으면 시트를 열 수 있는 사람 모두에게 「예배」 탭이 보입니다 — 실제로 지키는 것은 이 목록이 아니라 구글 시트의 공유 설정입니다.")
            }
        }
    }

    // MARK: - The team's chart folder

    /// 「MusicSheet」: the church shared drive's folder that charts for one
    /// song go into, chosen once through Google's picker (MusicSheetFolder).
    @ViewBuilder
    private var musicSheetSection: some View {
        Section {
            if let name = musicSheetName {
                LabeledContent("곡별 악보 폴더", value: name)
                if musicSheetProblem {
                    Label("이 폴더에 올리지 못했습니다 — 지워졌거나, 공유 드라이브 밖으로 옮겨졌거나, 권한이 없어졌습니다. 다시 골라 주세요. 그동안은 각자 드라이브에 올라갑니다.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if planning.isSignedIn {
                Button {
                    Task {
                        guard let id = await planning.pickFolder() else { return }
                        let name = await team.folderName(id) ?? "고른 폴더"
                        MusicSheetFolder.choose(id, name: name)
                        musicSheetName = name
                        musicSheetProblem = false
                    }
                } label: {
                    Label(musicSheetName == nil ? "「MusicSheet」 폴더 고르기 (시험용)" : "다시 고르기",
                          systemImage: "folder.badge.plus")
                }
                if musicSheetName != nil {
                    Button("고른 폴더 해제", role: .destructive) {
                        MusicSheetFolder.choose(nil, name: nil)
                        musicSheetName = nil
                        musicSheetProblem = false
                    }
                    .font(.caption)
                }
                if let message = planning.lastError {
                    Text(message).font(.caption2).foregroundStyle(.orange)
                }
            } else {
                AccountSignInButton(role: .church) {
                    await planning.signIn()
                    team.configure(auth: auth, planning: planning)
                }
            }
        } header: {
            Text("곡별 악보 폴더")
        } footer: {
            Text("📎로 올리는 곡별 악보와 전조해 올리는 악보가 교회 공유 드라이브의 이 폴더에 모입니다. 팀원마다 처음 한 번 구글 화면에서 그 폴더를 고르면 됩니다. 고르지 않으면 각자 드라이브의 「SolaPraise 악보」 폴더에 올라갑니다. 콘티 PDF는 지금처럼 콘티 폴더로 갑니다. 폴더 이름은 바꾸거나 공유 드라이브 안에서 옮겨도 됩니다.")
        }
    }

    // MARK: - A third translation

    /// NASB, NIV and the rest come from API.Bible, whose catalogue depends on
    /// the reader's own key — so the list is fetched rather than hardcoded.
    /// 새번역 and 개역개정 are not in it at any tier: 대한성서공회 licenses
    /// those directly and publishes no developer API.
    @ViewBuilder
    private var extraTranslationSection: some View {
        Section {
            SecureField("API.Bible key", text: Binding(
                get: { apiBibleKey },
                set: { apiBibleKey = $0; ReadingSettings.apiBibleKey = $0 }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Link("Get a free key at scripture.api.bible",
                 destination: URL(string: "https://scripture.api.bible/")!)
                .font(.footnote)

            if let chosen = extraVersion {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chosen.abbreviation).font(.subheadline.weight(.semibold))
                        Text("\(chosen.name) · \(chosen.language)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("해제") {
                        extraVersion = nil
                        ReadingSettings.extraVersion = nil
                    }
                    .font(.caption)
                }
            }

            if !apiBibleKey.isEmpty {
                Button {
                    Task { await loadVersions() }
                } label: {
                    HStack {
                        Text(availableVersions.isEmpty ? "번역본 불러오기" : "목록 새로고침")
                        Spacer()
                        if isLoadingVersions { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isLoadingVersions)
            }

            if let message = versionsError {
                Text(message).font(.caption).foregroundStyle(.orange)
            }

            if !availableVersions.isEmpty {
                Picker("번역본", selection: Binding(
                    get: { extraVersion?.id ?? "" },
                    set: { id in
                        let match = availableVersions.first { $0.id == id }
                        extraVersion = match
                        ReadingSettings.extraVersion = match
                    }
                )) {
                    Text("선택 안 함").tag("")
                    ForEach(availableVersions) { version in
                        Text("\(version.abbreviation) — \(version.language)").tag(version.id)
                    }
                }
            }
        } header: {
            Text("번역본 추가")
        } footer: {
            Text("NASB·NIV 등은 API.Bible 키로 불러올 수 있으며, 어떤 번역본이 보이는지는 키의 플랜에 따라 다릅니다. NIV는 상업적 사용이 허용되지 않습니다. 새번역과 개역개정은 대한성서공회가 직접 허락하는 저작물이라 어떤 API로도 받을 수 없습니다. 말씀 화면의 버튼으로 공회 사이트에서 읽을 수 있습니다.")
        }
    }

    private func loadVersions() async {
        isLoadingVersions = true
        versionsError = nil
        defer { isLoadingVersions = false }
        do {
            availableVersions = try await APIBibleClient().versions()
            if availableVersions.isEmpty {
                versionsError = "이 키로 사용할 수 있는 번역본이 없습니다."
            }
        } catch {
            versionsError = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    // MARK: - Manual refresh

    private var refreshSection: some View {
        Section {
            Button {
                Task { await runRefresh() }
            } label: {
                HStack {
                    Label("채널 새로고침", systemImage: "arrow.clockwise")
                    Spacer()
                    if feed.isRefreshing { ProgressView().controlSize(.small) }
                }
            }
            .disabled(feed.isRefreshing)

            if let refreshNote {
                Text(refreshNote).font(.caption).foregroundStyle(.secondary)
            }
            if let message = feed.errorMessage {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
        } header: {
            Text("채널")
        } footer: {
            Text(auth.isSignedIn
                 ? "로그인되어 있어 YouTube API로 영상을 가져옵니다. 시편 읽기 채널은 처음 한 번만 깊게(최대 1000개) 받아오며 약 20 units를 사용합니다."
                 : "로그인하면 영상 목록을 안정적으로 가져오고, 시편 듣기 카드에 필요한 과거 영상까지 받아옵니다. 로그인 전에는 불안정한 RSS만 사용합니다.")
        }
    }

    private func runRefresh() async {
        refreshNote = nil
        let client = auth.canReadYouTube ? AppServices.client(auth: auth, quota: quota) : nil
        await feed.refresh(purpose: nil, context: modelContext, client: client)
        let count = (try? modelContext.fetchCount(FetchDescriptor<CachedVideo>())) ?? 0
        refreshNote = "저장된 영상 \(count)개"
    }

    // MARK: - Today

    private var todaySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("API 사용량")
                    Spacer()
                    Text("\(quota.unitsUsed.formatted()) / \(QuotaLedger.dailyUnitLimit.formatted())")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: min(1, quota.fractionUsed))
                    .tint(quota.fractionUsed > 0.85 ? .orange : .accentColor)
            }
            .padding(.vertical, 2)

            HStack {
                Text("전체 검색")
                Spacer()
                Text("\(quota.searchesUsed) / \(QuotaLedger.dailySearchLimit)회")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("오늘 사용량")
        } footer: {
            Text("태평양 시간 자정에 초기화됩니다. 채널 업데이트는 무료 RSS라 들지 않고, 전체 검색은 1회 100, 재생목록 수정은 1회 50을 씁니다. 음원 찾기는 애플 검색을 쓰므로 이 사용량과 무관합니다.")
        }
    }

    /// The 보관 list: which one, by link, and the services already filed.
    private var studioSection: some View {
        Section {
            LabeledContent("보관 재생목록", value: ServiceArchive.playlistTitle + (archiveLinked == nil ? "" : " · 링크로 지정됨"))
            // The team's one list, by link: a collaborator's own account
            // does not list it, and would otherwise make a second.
            HStack {
                TextField("보관 재생목록 링크 붙여넣기", text: $archiveLink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote)
                    .onSubmit { Task { await linkArchive() } }
                Button("저장") { Task { await linkArchive() } }
                    .font(.caption)
                    .disabled(archiveLink.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let archiveNote {
                Text(archiveNote).font(.caption2).foregroundStyle(.orange)
            }

            HStack {
                Text("보관한 예배")
                Spacer()
                Text("\(archive.archivedDays.count)회")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if !archive.archivedDays.isEmpty {
                Button("보관 기록 지우기", role: .destructive) {
                    archive.forgetAll()
                }
            }
        } header: {
            Text("보관")
        } footer: {
            Text("예배가 끝나면 「예배」 탭의 「보관」으로 그날 찬양이 이 재생목록 맨 위에 모입니다. 링크를 저장해 두면 공동 작업자인 계정은 누구나 같은 목록에 보관합니다.")
        }
    }

    /// Looked up before it is kept, so a mistyped link says so.
    private func linkArchive() async {
        guard let id = YouTubePlaylistID.from(archiveLink.trimmingCharacters(in: .whitespaces)) else {
            archiveNote = "재생목록 링크가 아닙니다. 「list=」가 들어간 링크를 붙여 넣으세요."
            return
        }
        guard (try? await AppServices.client(auth: auth, quota: quota).playlist(id: id)) != nil else {
            archiveNote = "그 재생목록을 찾지 못했습니다. 비공개라면 링크 공유(일부 공개)로 바꾸세요."
            return
        }
        ServiceArchive.linkedId = id
        archiveLinked = id
        archiveLink = ""
        archiveNote = nil
    }

    // MARK: - Account

    /// The accounts, by what they are for — first in 설정, so which
    /// account does what is the first thing read here (AccountRole).
    ///
    /// The Signup 계정 first: who the person is to the team — the address
    /// on the Members tab, whichever sign-in it is (ActingAccount), and the
    /// name the team sees. Then the YouTube sign-in: where they search,
    /// play and keep playlists, and, as a collaborator, write the team's.
    /// Then 「찬양팀 Archive 올리기 (Drive)」, for whoever uploads charts
    /// — a second sign-in only because Google will not give Drive beside
    /// YouTube. Then what needs none of them.
    @ViewBuilder
    private var accountSection: some View {
        Section {
            signupRow
            accountUse("팀 시트", "참석 응답 · 파트 배정 · 순서와 곡 메모", systemImage: "person.2")
        } header: {
            Text("Signup 계정")
        } footer: {
            Text("팀 시트 Members 탭에 적힌 주소로 응답합니다 — 개인 Gmail이어도 됩니다. 로그인한 계정이 명단에 없으면 「명단에 있는 다른 계정으로 로그인」으로 그 주소를 하나 더 연결하세요(아래 찬양팀 Archive 자리에 들어갑니다). 두 계정이 모두 명단에 있으면 응답할 주소를 고를 수 있습니다.")
        }

        Section {
            if auth.isSignedIn {
                accountRow(.youtube, email: auth.email, name: auth.displayName, avatar: auth.avatarURL)
                if auth.sessionExpired {
                    // The account's own name is on the screen above, which is
                    // exactly why this has to be said out loud: everything
                    // looks signed in and nothing can be authorised.
                    Label("로그인이 만료되었습니다. 다시 로그인하세요.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button {
                        Task {
                            auth.signOut()
                            await auth.signIn()
                        }
                    } label: {
                        Label("YouTube 계정 다시 로그인", systemImage: "arrow.clockwise")
                    }
                }
            } else {
                AccountSignInButton(role: .youtube, prominent: true, explains: false) { await auth.signIn() }
            }
            accountUse("내 재생목록", "보관함에서 보기 · 편집, 영상을 재생목록에 추가",
                       systemImage: "play.rectangle.on.rectangle")
            accountUse("팀 재생목록", "공동 작업자로 들어가 있으면 콘티 내보내기 · 「\(ServiceArchive.playlistTitle)」 보관",
                       systemImage: "music.note.list")
        } header: {
            Text(AccountRole.youtube.name)
        } footer: {
            Text("검색과 재생을 주로 하는 개인 계정(Premium)입니다. 대부분의 팀원은 이 로그인 하나로 응답과 재생목록이 모두 됩니다. 듣기만 하는 팀원은 없어도 됩니다.")
        }

        Section {
            if planning.isSignedIn {
                accountRow(.church, email: planning.email, name: nil, avatar: nil)
            } else {
                AccountSignInButton(role: .church, explains: false) {
                    await planning.signIn()
                    team.configure(auth: auth, planning: planning)
                    if let id = TeamSheetSource.current { await team.load(sheetId: id) }
                }
            }
            accountUse("드라이브", "악보 · 콘티 PDF를 찬양팀 Archive에 올리기", systemImage: "icloud.and.arrow.up")
            if let message = planning.lastError {
                Text(message).font(.caption2).foregroundStyle(.orange)
            }
            if planning.isSignedIn {
                Button("찬양팀 Archive 연결 해제") {
                    planning.signOut()
                    churchYouTube.signOut()
                    team.configure(auth: auth, planning: planning)
                }
                .font(.caption)
            }
        } header: {
            Text("찬양팀 Archive 올리기 (Drive)")
        } footer: {
            Text("악보를 올리는 사람만 필요합니다. Google이 YouTube와 드라이브 권한을 한 번에 주지 않아 따로 연결합니다 — 같은 계정이어도 됩니다. 교회 정보 시트(설교 제목 등)도 이 계정으로 읽습니다.")
        }

        // What needs none of them — most of the app.
        Section {
            accountUse("말씀 · 찬양 · 홈", "보기 · 재생 · 검색 · 성경 읽기", systemImage: "play.circle")
            accountUse("예배 탭 보기", "읽기 전용 — 팀 시트가 「링크가 있는 모든 사용자」 보기로 공유되어 있을 때",
                       systemImage: "eye")
            accountUse("악보 · 콘티 · 재생목록", "올라온 악보와 콘티 PDF, 팀 재생목록은 링크로 열립니다", systemImage: "doc.richtext")
            if auth.isSignedIn || planning.isSignedIn || churchYouTube.isSignedIn {
                Button("모두 로그아웃", role: .destructive) {
                    // Every account. Signing out of Google while the other
                    // grant's refresh token stayed in the Keychain left the
                    // app still writing to the team sheet as somebody who had
                    // just signed out — on a shared iPad that is somebody
                    // else's name on the answer.
                    auth.signOut()
                    planning.signOut()
                    churchYouTube.signOut()
                    team.reset()
                    dismiss()
                }
            }
        } header: {
            Text("로그인 없이")
        } footer: {
            Text("로그인은 쓰는 순간에만 묻습니다 — 응답하거나 재생목록을 고칠 때.")
        }
    }

    /// The Signup 계정: the address answers go in under, which sign-in it
    /// is, and the name the team sees — with the way to change the name,
    /// to put the address on the roster when it is not there, and, when
    /// both sign-ins are on it, to choose which answers.
    @ViewBuilder
    private var signupRow: some View {
        if let email = team.actingEmail(auth: auth, planning: planning) {
            let kind = team.actingKind(auth: auth, planning: planning)
            let member = team.members.first { $0.email.caseInsensitiveCompare(email) == .orderedSame }
            let sheetId = TeamSheetSource.current
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("팀에서 보이는 이름").font(.caption).foregroundStyle(.secondary)
                        if let member {
                            Text(member.name.isEmpty ? "이름 없음" : member.name)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(member.name.isEmpty ? .secondary : .primary)
                        } else if team.members.isEmpty {
                            Text("명단을 아직 읽지 않았습니다").font(.body).foregroundStyle(.secondary)
                        } else {
                            Text("명단에 없음").font(.body.weight(.semibold)).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    if nameBusy {
                        ProgressView().controlSize(.small)
                    } else if sheetId != nil, !team.members.isEmpty {
                        Button(member == nil ? "명단에 올리기" : "바꾸기") {
                            nameDraft = member?.name ?? ""
                            nameNote = nil
                            editingName = true
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }
                }
                Text(email + (kind.map { " · \($0.role.name)" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if member == nil, !team.members.isEmpty {
                    Text("이 주소는 Members 탭에 없어 응답이 「미응답」으로 보입니다. 명단에 적힌 계정으로 로그인하거나, 이 주소를 명단에 올리세요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    // The way to the listed address, by what it does: it is
                    // the second sign-in (찬양팀 Archive), which nobody took
                    // for "answer as my other account".
                    Button {
                        Task { await team.signInListedAccount(auth: auth, planning: planning) }
                    } label: {
                        Label("명단에 있는 다른 계정으로 로그인", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
                    .padding(.top, 2)
                    if let message = team.errorMessage, message.contains("Members 탭에 없습니다") {
                        Text(message).font(.caption2).foregroundStyle(.orange)
                    }
                }
                if let nameNote {
                    Text(nameNote).font(.caption2).foregroundStyle(.orange)
                }
            }
            .alert(member == nil ? "명단에 올리기" : "팀에서 보이는 이름", isPresented: $editingName) {
                TextField("팀에서 부르는 이름", text: $nameDraft)
                Button("취소", role: .cancel) {}
                Button(member == nil ? "올리기" : "바꾸기") {
                    guard let sheetId else { return }
                    Task { await saveName(member: member, email: email, sheetId: sheetId) }
                }
                .disabled(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text(member == nil
                     ? "팀 시트 Members 탭에 이 주소와 이름이 들어가고, 응답 탭에 내 열이 생깁니다."
                     : "Members 탭의 이름, 응답 탭의 내 열 제목, 앞으로의 예배에 배정된 자리의 이름이 함께 바뀝니다.")
            }

            // Both addresses on the roster: which one answers is the
            // person's to say, and remembered.
            if team.bothOnRoster(auth: auth, planning: planning) {
                Picker("응답할 주소", selection: Binding(
                    get: { kind ?? .main },
                    set: { team.chooseActing($0, auth: auth, planning: planning) }
                )) {
                    Text(auth.email ?? "").tag(ActingAccount.main)
                    Text(planning.email ?? "").tag(ActingAccount.archive)
                }
                .font(.subheadline)
            }
        } else {
            HStack {
                Text("로그인하지 않았습니다. 응답하려면 Members 탭에 적힌 계정으로 로그인하세요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                // Directly: 설정 is itself a sheet, and the app's prompt is
                // presented from behind it. The YouTube sign-in is the one
                // most of a team signs up with.
                Button("로그인") { Task { await auth.signIn() } }
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
            }
        }
    }

    private func saveName(member: TeamStore.Member?, email: String, sheetId: String) async {
        nameBusy = true
        defer { nameBusy = false }
        if member != nil {
            nameNote = await team.renameMember(email: email, to: nameDraft, sheetId: sheetId)
        } else {
            let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { nameNote = "이름을 적어 주세요."; return }
            await team.addMember(email: email, name: name, sheetId: sheetId)
            nameNote = team.errorMessage
            if nameNote == nil { await team.load(sheetId: sheetId) }
        }
    }

    /// The members' password and the channel manager: for a few, kept
    /// below the rest.
    @ViewBuilder
    private var churchChannelSection: some View {
        // Members: the church's password for its sealed 관심 채널 list.
        Section {
            LabeledContent("교회 멤버 암호", value: hasChurchPassword ? "저장됨" : "없음")
            if hasChurchPassword {
                Button("암호 지우기", role: .destructive) {
                    SharedChannelList.password = nil
                    hasChurchPassword = false
                }
            }
        } footer: {
            Text("교회의 일부 공개 예배 목록(관심 채널)을 여는 암호입니다. 보관함이나 그 채널 페이지에서 입력하며, 이 기기에만 저장됩니다.")
        }

        // For whoever manages the church's 교제 channel. Its own grant,
        // read-only — see ChannelManagerAuth.
        Section {
            if channelManager.isSignedIn {
                LabeledContent("채널 관리 계정", value: channelManager.email ?? "")
                Button("연결 해제", role: .destructive) { channelManager.signOut() }
            } else {
                AccountSignInButton(role: .channelManager) { await channelManager.signIn() }
            }
        } footer: {
            Text("교회 교제 채널(예: Cornerstone TV)을 관리하는 분만 필요합니다. 연결하면 그 채널 페이지 오른쪽 위에 「멤버 공유」가 나타나, 일부 공개 예배를 암호화해 멤버에게 공유할 수 있습니다. YouTube 읽기 권한만 받으며, 위의 계정들은 바뀌지 않습니다. 브랜드 채널이면 로그인할 때 그 채널을 고르세요.")
        }
    }

    private func accountRow(_ role: AccountRole, email: String?, name: String?, avatar: URL?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let avatar {
                CachedAsyncImage(url: avatar) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 36, height: 36)
                .clipShape(Circle())
            } else {
                Image(systemName: role.symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(.tint)
                    .frame(width: 36, height: 36)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(role.name).font(.caption.weight(.semibold)).foregroundStyle(.tint)
                if let name { Text(name).font(.body) }
                if let email {
                    Text(email).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func accountUse(_ feature: String, _ account: String, systemImage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature).font(.subheadline)
                Text(account).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// The version and the app's own key, at the bottom of the first page.
    @ViewBuilder
    private var aboutRows: some View {
        LabeledContent("버전", value: Bundle.main.shortVersion)
        LabeledContent("YouTube 키", value: AppSecrets.hasYouTubeAPIKey ? "앱에 포함됨" : "없음 — 모든 기능에 로그인 필요")
    }
}

// MARK: - Row

private struct ChannelRow: View {
    let channel: Channel
    let onTogglePin: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let url = channel.thumbnailURL {
                CachedAsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 28, height: 28)
                .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 26))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(channel.title).font(.body).lineLimit(1)
                if let handle = channel.handle {
                    Text(handle).font(.caption2).foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button(action: onTogglePin) {
                Image(systemName: channel.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(channel.isPinned ? .orange : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(channel.isPinned ? "채널 고정 해제" : "채널 고정")
        }
    }
}

extension Bundle {
    var shortVersion: String {
        (object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "—"
    }
}

/// The call before the offering, printed with the 헌금송 (OfferingNote).
private struct OfferingCallSettingsView: View {
    @AppStorage(OfferingNote.callKey) private var call = ""

    var body: some View {
        Form {
            Section {
                TextEditor(text: Binding(get: { call.isEmpty ? OfferingNote.defaultCall : call },
                                         set: { call = $0 }))
                    .frame(minHeight: 160)
            } footer: {
                Text("헌금송으로 지정한 곡의 악보와 콘티 PDF에 헌금기도자와 함께 나옵니다. 이 기기에 저장됩니다.")
            }
            Section {
                Button("처음 문구로 되돌리기") { call = "" }
                    .disabled(call.isEmpty)
            }
        }
        .navigationTitle("헌금 안내 문구")
        .navigationBarTitleDisplayMode(.inline)
    }
}
