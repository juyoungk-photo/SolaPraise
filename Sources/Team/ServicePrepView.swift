//
//  ServicePrepView.swift
//  SolaPraise
//
//  예배 준비 — one Sunday, everything needed to play it.
//
//  A playlist is an ordered list of videos. A service is that plus the date,
//  the roles, who filled them, the key each song is actually in, the leader's
//  notes, and the charts the team has made. This screen is where those stop
//  being four places.
//

import SwiftUI
import SwiftData

struct ServicePrepView: View {
    @EnvironmentObject private var auth: GoogleAuthManager
    /// Acted on, not drawn — see Unobserved.
    @Environment(\.playerActions) private var host: PlayerHost!
    @EnvironmentObject private var team: TeamStore
    @EnvironmentObject private var planning: PlanningAuth
    @EnvironmentObject private var churchYouTube: ChurchYouTubeAuth
    @Environment(\.modelContext) private var modelContext

    @Query(sort: [SortDescriptor(\SavedSong.createdAt, order: .reverse)])
    private var sheets: [SavedSong]

    @State private var showSettings = false
    /// 「이 계정을 명단에 추가」: the name, asked before the row is written.
    @State private var askingJoinName = false
    @State private var joinName = ""
    /// The address 「팀 명단에 올리기」 adds.
    @State private var joiningEmail: String?
    /// An answer given before the account was on the roster, saved once
    /// it is — rather than asking for the same tap twice.
    @State private var pendingAnswer: (status: SignupStatus, service: TeamService)?

    @Query(sort: [SortDescriptor(\CachedPlaylist.title)])
    private var allPlaylists: [CachedPlaylist]

    /// A push waiting on confirmation, because it rewrites the sheet the
    /// team reads on Sunday morning.
    /// A playlist waiting to be pushed, as plain values.
    ///
    /// It used to be a CachedPlaylist, which is a SwiftData model — fine for
    /// something pinned in the 찬양 tab, wrong for one the picker just found
    /// in the account or created a moment ago, neither of which is in the
    /// store.
    @State private var isPushing = false
    @State private var pushNote: String?
    @State private var live: TeamService?
    @State private var responding: TeamService?

    @Environment(\.quotaLedger) private var quota: QuotaLedger!   // for clients only — see Unobserved

    private var pinnedPlaylists: [CachedPlaylist] {
        allPlaylists.filter { $0.purposeRaw == Purpose.worship.rawValue }
    }

    private var sheetId: String? { TeamSheetSource.current }

    private var access: TeamAccess.State {
        // The address that answers, not the one that plays YouTube. With the
        // church account connected those are different addresses, and
        // judging membership by the YouTube one meant you could be on the
        // roster under a name your own answers were never filed under —
        // your row said 미응답 while your answer sat there under the other
        // address.
        TeamAccess.evaluate(
            sheetId: sheetId,
            email: team.actingEmail(auth: auth, planning: planning),
            displayName: team.actingKind(auth: auth, planning: planning) == .archive ? planning.email : auth.displayName,
            roster: team.memberEmails
        )
    }
    /// The open service — what the toolbar, the push and the archive act on.
    private var service: TeamService? {
        switch expansion {
        case .auto:          return team.upcoming
        case .none:          return nil
        case .day(let day):  return team.services.first {
            Calendar.current.isDate($0.date, inSameDayAs: day)
        } ?? team.upcoming
        }
    }

    private func isOpen(_ candidate: TeamService) -> Bool {
        openDays.contains(Calendar.current.startOfDay(for: candidate.date))
    }

    /// Every row showing its 순서: the one in hand, and any opened since and
    /// not closed. While nothing has been tapped, the one in hand alone.
    private var openDays: Set<Date> {
        opened ?? Set(service.map { [Calendar.current.startOfDay(for: $0.date)] } ?? [])
    }

    /// A tap opens a row where it is and leaves the others as they are.
    ///
    /// Opening one used to close the one that was open. When that one was
    /// above, the list moved its rows for the closing while it opened the
    /// row below, and the weeks between slid through each other; closed
    /// first, the list lost its place and the tapped week jumped. The user:
    /// 자연스럽게 아래로 unfold. Left open, nothing above the tap moves, and
    /// the rows below make room.
    private func toggle(_ candidate: TeamService) {
        let day = Calendar.current.startOfDay(for: candidate.date)
        var days = openDays
        withAnimation(.snappy(duration: 0.25)) {
            if days.remove(day) != nil {
                // The one in hand closed: the latest still open is, if any.
                if isCurrent(candidate) {
                    expansion = days.max().map { .day($0) } ?? .none
                }
            } else {
                // No scrolling. Opening a row used to pull it to the top of
                // the screen, which moved everything the eye was holding on
                // to — you tapped a week and the list jumped somewhere
                // else. The row opens where it already is.
                days.insert(day)
                expansion = .day(candidate.date)
            }
            opened = days
        }
    }

    /// The service the toolbar, the push and the archive act on.
    private func isCurrent(_ candidate: TeamService) -> Bool {
        service.map { Calendar.current.isDate($0.date, inSameDayAs: candidate.date) } ?? false
    }

    // `@Kept`, not `@AppStorage`, here and below: that draws this whole
    // tab again at every write to the defaults, whatever the key, and the
    // quota ledger writes at each call to YouTube (KeptDefault).
    /// The part you usually take, remembered by ResponseSheet. Lets the
    /// switch answer on its own instead of making every yes a two-step.
    @Kept("team.usualRole") private var usualRole = ""

    @StateObject private var archiveStore = ServiceArchive()

    /// Which service is open. `.auto` means "the next one", which is what
    /// anyone opening this tab is here for; tapping a row pins it open and
    /// tapping it again closes everything.
    private enum Expansion: Equatable { case auto, none, day(Date) }
    @State private var expansion: Expansion = .auto
    /// The rows open by hand — see openDays; nil until the first tap.
    @State private var opened: Set<Date>?

    /// Set by the List's ScrollViewReader so opening a row can bring it into
    /// view — a row near the bottom would otherwise unfold off screen.
    @State private var scrollTo: ((Date) -> Void)?
    @State private var showHealth = false

    /// What the switch was asked to be, per service, while the write is in
    /// flight — see answerControl.
    /// The answer a row was just given, held until the write settles. The
    /// stored value does not change until the sheet has been written, so
    /// without this a button would light up and go straight back out.
    @State private var inFlight: [String: SignupStatus?] = [:]
    /// Why a particular row's answer did not take.
    @State private var rowError: [String: String] = [:]
    /// Done once per appearance of the list, not on every layout pass.
    @State private var didLandOnUpcoming = false
    /// Months folded or opened by hand, kept on this device — "2026-10:0"
    /// folded, ":1" open, one a line — see monthHeader.
    @Kept("team.monthFolds") private var monthFoldsRaw = ""
    /// A chart the team already made, opened from a 콘티 row.
    @State private var openChart: SavedSong?
    /// The song a picked audio file will be analysed as.
    /// The chip a leader tapped, and what it was about.
    @State private var assigning: AssignmentTarget?
    /// The service whose 찬양 are being filled from a playlist.
    @State private var fillingFrom: TeamService?
    /// A playlist's songs read and waiting for their titles to be checked.
    @State private var reviewing: PushReview?
    struct PushReview: Identifiable {
        let service: TeamService
        let playlistTitle: String
        var songs: [TeamSong]
        /// Open at once, while the playlist and the Songs tab are read.
        var loading = false
        /// What the service already has on the Songs tab, to merge with.
        var existing: [TeamSong] = []
        /// The title each video carries on the sheet, read once.
        var sheetTitles: [String: String] = [:]
        let id = UUID()
    }
    @State private var exportingTo: TeamService?
    /// The playlist chosen in the picker, filled in once it has closed —
    /// the review opens then, not over a sheet still going away.
    @State private var pendingFill: (playlistId: String, title: String, service: TeamService)?
    @State private var buildingPDF = false
    /// The service whose 악보 are open on the stand.
    /// 전체 악보 open: the service, and the song it opens at — the one
    /// whose title was tapped. One value, so the start cannot lag the open.
    @State private var standOpen: StandOpen?
    /// The service whose 지난 예배 record is being previewed.
    @State private var recording: TeamService?
    /// Assignments already seen on this device, so each is said once.
    @Kept("team.seenAssignments") private var seenAssignmentsRaw = ""
    /// A 콘티 version asked to be taken off, waiting for 「지우기」.
    @State private var removingConti: (file: Attachment, service: TeamService)?
    /// 「콘티 vN 내리기」, asked before it is done.
    @State private var takingDown: (version: ContiVersion, service: TeamService)?
    struct StandOpen: Identifiable {
        let service: TeamService
        var startSong: String? = nil
        /// The 콘티 put up (ContiManifest), rather than the one being
        /// prepared.
        var published = false
        /// Which version put up, from the 콘티 menu's list; nil, the latest.
        var version: Int? = nil
        /// Made into a PDF for the 콘티 folder as it opens — this opening
        /// only. A flag kept on the screen instead stayed up after the
        /// first, and every stand opened later made and put up another
        /// PDF, of the 콘티 being prepared too (audit, 2026-11-14).
        var exportOnOpen = false
        /// Straight into 연주 모드: 전체 악보 is to play from (user,
        /// 2026-11-20). Not on making a PDF or switching sets.
        var performing = false
        let id = UUID()
    }
    /// One song's chart on the stand — its 악보 button.
    @State private var standSong: SongStand?

    struct SongStand: Identifiable {
        let service: TeamService
        let song: String
        var id: String { service.id + "|" + song }
    }
    @State private var preparingStand = false
    /// The stand was opened to make the next 콘티 version.
    /// 「새 콘티 vN 만들기」 asked, waiting for its yes.
    @State private var publishing: TeamService?
    @State private var publishBusy = false
    @State private var publishNote: String?
    @State private var assigningConti: (file: Attachment, service: TeamService)?
    /// 「받은 콘티 PDF 불러오기」: the service a file is being picked for,
    /// the file read into songs, and whether it is being read.
    @State private var importPicking: TeamService?
    @State private var importJob: ContiImportJob?
    /// What 「순서 추가 및 조정」 opens with after an import.
    @State private var importArrangement: ContiArrangement?
    /// A PDF shared to the app, waiting for its service to be chosen.
    @ObservedObject private var incoming = IncomingConti.shared
    @State private var incomingFile: IncomingConti.File?
    @State private var readingImport = false
    @State private var importNote: String?
    @State private var confirming = false
    @State private var confirmTidy = false
    @State private var tidying = false
    @State private var tidyNote: String?
    @State private var repairing = false
    @State private var reordering: TeamService?
    /// 순서 요약 보내기's paragraph, open to edit.
    @State private var summary: ContiSummaryDraft?
    /// 재생목록에서 찬양 채우기, asked from inside 순서 추가 및 조정.
    @State private var fillAfterReorder: TeamService?
    /// The song open in 곡 정보.
    @State private var songInfo: SongInfoTarget?
    /// 순서에 넣기 from the church sheet: which service is being written, and
    /// what each one's last run did.
    @State private var applyingChurch: String?
    @State private var churchApplied: [String: String] = [:]

    /// iPad has room for the chips beside the service; a phone does not, and
    /// on a phone they stay on a second line.
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    private var isWide: Bool { sizeClass == .regular }

    var body: some View {
        publishAlert(screen)
    }

    private var screen: some View {
        NavigationStack {
            Group {
                if team.isLoading && team.services.isEmpty {
                    ProgressView("팀 시트 불러오는 중…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !team.services.isEmpty {
                    // Not "if there is a selected service": closing every row
                    // left nothing selected, and the screen then claimed
                    // there were no services at all.
                    content()
                } else if team.isGuest, team.errorMessage != nil {
                    // The first screen a new member sees. It used to speak
                    // to the leader — link sharing, and Google's English —
                    // which is kept, folded, for whoever needs it.
                    signInFirst(detail: "로그인 없이 보려면 팀 시트가 「링크가 있는 모든 사용자」에게 보기로 공유되어 있어야 합니다."
                                + (team.errorMessage.map { "\n\n\($0)" } ?? ""))
                } else if case .notAMember(let email) = access {
                    ContentUnavailableView {
                        Label("명단에 없는 계정입니다", systemImage: "person.crop.circle.badge.questionmark")
                    } description: {
                        Text("\(email) 은 팀 시트의 Members 탭에 없습니다. 처음이면 명단에 올리고, 명단에 다른 주소로 올라 있으면 그 주소로 로그인하세요.")
                    } actions: {
                        joinActions(email: email)
                    }
                } else if (auth.isSignedIn && !auth.canUseSheets) || (team.needsAuthorization && (auth.isSignedIn || planning.isSignedIn)) {
                    // Signed in only as the church account too: its refusal
                    // read as 「예정된 예배가 없습니다」.
                    sheetTrouble
                } else if team.actingEmail(auth: auth, planning: planning) == nil, !team.isGuest {
                    // Signed out, and a build that cannot read without a
                    // sign-in: this said there were no services, with no
                    // way to sign in on the screen.
                    signInFirst(detail: nil)
                } else {
                    ContentUnavailableView(
                        "예정된 예배가 없습니다",
                        systemImage: "calendar",
                        description: Text(team.errorMessage
                                          ?? "팀 시트의 Schedule 탭에 날짜를 추가하면 여기에 나타납니다.")
                    )
                }
            }
            .bottomChrome()
            .alert("팀 명단에 올리기", isPresented: $askingJoinName) {
                TextField("팀에서 부르는 이름", text: $joinName)
                Button("취소", role: .cancel) { pendingAnswer = nil }
                Button("올리기") { Task { await join() } }
                    .disabled(joinName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("\(joiningEmail ?? "이 계정")과 이 이름이 팀 시트 Members 탭에 올라가고, 응답 탭에 내 열이 생깁니다. 응답과 배정은 이 이름으로 보입니다."
                     + (pendingAnswer.map { "\n올리고 나면 \(RosterMessage.day($0.service.date)) 「\($0.status.label)」 응답을 이어서 저장합니다." } ?? ""))
            }
            .navigationTitle("예배 준비")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .refreshable { if let sheetId { await team.load(sheetId: sheetId) } }
            // The coming week's charts read now, in the background, so 전체
            // 악보 and its 연주 모드 open in the 콘티's keys with nothing to
            // wait for (user, 2026-11-20). Again when a chart or a 콘티
            // version comes in; a chart read once is not read again.
            .task(id: aheadKey) { await readAheadComing() }
            .task {
                #if DEBUG
                // 「받은 콘티 PDF 불러오기」 as if the file were picked.
                if let path = DebugHarness.importContiPath {
                    try? await Task.sleep(for: .seconds(2))
                    if let next = team.upcoming { await readImport(URL(fileURLWithPath: path), for: next) }
                }
                if DebugHarness.openStand,
                   let first = team.services.first(where: { Calendar.current.isDateInToday($0.date) }) ?? team.services.first {
                    // Give the folder a moment to be read, then open as a tap would.
                    try? await Task.sleep(for: .seconds(3))
                    await placeContiPages(first)
                    let songs = team.plan(for: first).filter { $0.kind == .song }
                    let start = DebugHarness.standSong.flatMap { songs.indices.contains($0 - 1) ? songs[$0 - 1].title : nil }
                    standOpen = StandOpen(service: first, startSong: start)
                }
                if DebugHarness.openSummary {
                    try? await Task.sleep(for: .seconds(2))
                    if let first = team.services.first(where: { service in
                        !service.isPast && team.plan(for: service).contains { $0.kind == .song }
                    }) {
                        summary = ContiSummaryDraft(text: summaryText(first))
                    }
                }
                // -uiTestSongInfo 2: 곡 정보 for the first coming service's
                // second song.
                // The sample team may not be in yet when this tab comes up.
                // And a sheet asked for while the tab is still coming up
                // does not stay: a moment first, as a tap would give it.
                if DebugHarness.songInfoIndex != nil {
                    for _ in 0..<40 where team.services.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
                    try? await Task.sleep(for: .seconds(3))
                }
                if let nth = DebugHarness.songInfoIndex,
                   let service = team.services.filter({ !$0.isPast }).sorted(by: { $0.date < $1.date }).first {
                    let songs = team.plan(for: service).filter { $0.kind == .song }
                    if songs.indices.contains(nth - 1) {
                        songInfo = SongInfoTarget(service: service, item: songs[nth - 1])
                    }
                }
                if DebugHarness.seedTeam { return }
                #endif
                team.configure(auth: auth, planning: planning)
                // The sheet as last read, at once — kept on the device, so a
                // sanctuary without a connection still has the services and
                // the way to their charts. A read that succeeds replaces it.
                if team.services.isEmpty, let sheetId { team.showKept(sheetId: sheetId) }
                // An account that can read the sheet, or — signed out — the
                // app's key, for a sheet shared to anyone with the link.
                guard auth.canUseSheets || planning.isSignedIn || team.isGuest else { return }
                if let sheetId, team.services.isEmpty || team.offlineSince != nil {
                    await team.load(sheetId: sheetId)
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $exportingTo) { service in
                ExportToPlaylistSheet(service: service)
                    .environmentObject(team)
            }
            // An alert, not a confirmation dialog: on an iPad that is a
            // popover pointing at the view it hangs from — here the whole
            // screen — and it came up clipped, its button hard to find.
            .alert(takingDown.map { "콘티 v\($0.version.version) 내리기" } ?? "",
                   isPresented: Binding(get: { takingDown != nil }, set: { if !$0 { takingDown = nil } }),
                   presenting: takingDown) { target in
                Button("내리기", role: .destructive) {
                    Task {
                        guard let sheetId else { return }
                        if let failure = await team.takeDownConti(version: target.version.version, files: target.version.files,
                                                                  service: target.service, sheetId: sheetId) {
                            pushNote = failure
                        } else {
                            Toast.shared.show("콘티 v\(target.version.version) 내림")
                        }
                    }
                }
                Button("취소", role: .cancel) {}
            } message: { target in
                let newest = target.version.version == team.latestManifest(for: target.service)?.version
                Text("멤버 앱의 전체 악보에서 이 콘티가 빠지고"
                     + (target.version.files.isEmpty ? "" : ", 콘티 폴더의 PDF도 지워집니다")
                     + ". "
                     + (newest ? "다음에 만드는 콘티의 번호는 다시 v\(target.version.version)입니다. " : "")
                     + "순서와 악보 선택은 그대로입니다.")
            }
            .alert("이 콘티를 지울까요?",
                   isPresented: Binding(get: { removingConti != nil }, set: { if !$0 { removingConti = nil } }),
                   presenting: removingConti) { target in
                Button("지우기", role: .destructive) {
                    Task {
                        guard let sheetId else { return }
                        if let failure = await team.removeConti(target.file, sheetId: sheetId) {
                            pushNote = failure
                        } else {
                            Toast.shared.show("콘티를 지웠습니다")
                        }
                    }
                }
                Button("취소", role: .cancel) {}
            } message: { target in
                Text("「\((target.file.name as NSString).deletingPathExtension)」 파일 하나가 지워집니다 — 곡마다 나뉜 페이지도 함께 없어집니다. 팀 시트의 첨부에서 빠지고, 이 계정이 올린 파일이면 드라이브에서도 지워집니다. 되돌릴 수 없습니다.")
            }
            .sheet(item: $reviewing) { review in
                SongTitleReviewSheet(playlistTitle: review.playlistTitle, songs: review.songs, loading: review.loading,
                                     remembered: { song in
                                         song.videoId.flatMap {
                                             SongTitleChoices.title(for: $0, from: song.startSeconds, to: song.endSeconds)
                                                 ?? review.sheetTitles[$0]
                                         }
                                     },
                                     existing: review.existing,
                                     onSend: { songs in
                                         reviewing = nil
                                         Task { await write(songs, to: review.service) }
                                     },
                                     onCancel: { reviewing = nil })
            }
            .sheet(item: $fillingFrom, onDismiss: {
                guard let next = pendingFill else { return }
                pendingFill = nil
                Task { await push(next.playlistId, title: next.title, to: next.service) }
            }) { service in
                FillFromPlaylistSheet(
                    service: service,
                    pinned: pinnedPlaylists,
                    sheetId: sheetId
                ) { playlistId, title in
                    // Straight in, against THIS service.
                    //
                    // It used to raise a confirmation that then pushed to
                    // `service` — "whichever row is expanded" — rather than
                    // to the one the picker was opened from. With 주일예배 and
                    // 팀연습 on the same day, `.day` matching returns the
                    // first of them, so a 콘티 could land on the wrong
                    // service entirely. The service is right here in the
                    // closure; there is no reason to go looking for it.
                    // Read once the picker has gone (its onDismiss).
                    pendingFill = (playlistId, title, service)
                }
                .environmentObject(auth)
                .environmentObject(quota)
                .environmentObject(team)
            }
            .sheet(item: $assigning) { target in
                AssignRoleSheet(
                    service: target.service,
                    role: target.role,
                    person: target.person,
                    sheetId: sheetId
                )
                .environmentObject(team)
            }
            .fullScreenCover(item: $live) { LiveServiceView(service: $0) }
            .sheet(isPresented: $showHealth) {
                SheetHealthView(sheetId: sheetId)
                    .environmentObject(team)
                    .environmentObject(auth)
                    .environmentObject(planning)
            }
            .sheet(isPresented: Binding(get: { assigningConti != nil }, set: { if !$0 { assigningConti = nil } })) {
                if let entry = assigningConti {
                    ContiPagesSheet(attachment: entry.file,
                                    songs: team.plan(for: entry.service).filter { $0.kind == .song }.map(\.title))
                        .environmentObject(team)
                }
            }
            .fileImporter(isPresented: Binding(get: { importPicking != nil }, set: { if !$0 { importPicking = nil } }),
                          allowedContentTypes: [.pdf]) { result in
                guard let service = importPicking, case .success(let url) = result else { return }
                importPicking = nil
                Task { await readImport(url, for: service) }
            }
            // An alert, not a confirmation dialog: on iPad that is a
            // popover anchored to this whole screen, and it came up as an
            // empty sliver under the title.
            .alert("받은 콘티 불러오기",
                   isPresented: Binding(get: { incomingFile != nil }, set: { if !$0 { incomingFile = nil } }),
                   presenting: incomingFile) { file in
                ForEach(incomingTargets) { service in
                    Button(service.date.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated)) + " " + service.title) {
                        incomingFile = nil
                        Task { await readImport(file.data, name: file.name, for: service) }
                    }
                }
                Button("취소", role: .cancel) { incomingFile = nil }
            } message: { file in
                Text("「\((file.name as NSString).deletingPathExtension)」을(를) 어느 예배의 순서로 만들까요?")
            }
            .onChange(of: incoming.pending?.id) { _, _ in takeIncoming() }
            .onAppear { takeIncoming() }
            // Reading takes a few seconds, and an error has to be seen
            // whether the 순서 is empty or not.
            .overlay(alignment: .bottom) {
                if readingImport {
                    Label("받은 콘티를 읽는 중…", systemImage: "doc.text.magnifyingglass")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 90)
                }
            }
            .alert("받은 콘티", isPresented: Binding(get: { importNote != nil && !readingImport },
                                                   set: { if !$0 { importNote = nil } })) {
                Button("확인", role: .cancel) { importNote = nil }
            } message: {
                Text(importNote ?? "")
            }
            .sheet(item: $importJob, onDismiss: {
                // Songs read into a 순서 already begun: 「순서 추가 및 조정」
                // next, in the file's order, to delete what is to go.
                if let arrangement = importArrangement { reordering = arrangement.service }
            }) { job in
                if let sheetId {
                    ContiImportSheet(job: job, sheetId: sheetId, onArranged: { importArrangement = $0 })
                        .environmentObject(team)
                        .environmentObject(auth)
                        .environmentObject(planning)
                }
            }
            .sheet(item: $recording) { service in
                ServiceRecordSheet(service: service, sheetId: sheetId)
                    .environmentObject(team)
            }
            .fullScreenCover(item: $standOpen) { standCover($0) }
            .fullScreenCover(item: $standSong) { songCover($0) }
            .sheet(item: $responding) { ResponseSheet(service: $0) }
            .sheet(item: $reordering, onDismiss: {
                importArrangement = nil
                // 「재생목록에서 찬양 채우기」 chosen inside it: the picker
                // comes up once it has gone — two sheets cannot be up at once.
                guard let service = fillAfterReorder else { return }
                fillAfterReorder = nil
                fillingFrom = service
            }) { service in
                ReorderPlanSheet(service: service, sheetId: sheetId,
                                 canFill: !isPushing,
                                 onFill: { fillAfterReorder = service; reordering = nil },
                                 arrangement: importArrangement)
                    .environmentObject(team)
            }
            .sheet(item: $summary) { ContiSummarySheet(draft: $0) }
            .navigationDestination(item: $openChart) { LeadSheetView(song: $0) }
        }
    }

    // MARK: - Joining the team

    /// Signed out: what to do, in a member's words; the leader's details
    /// folded under it.
    private func signInFirst(detail: String?) -> some View {
        ContentUnavailableView {
            Label("로그인하면 팀 일정이 보입니다", systemImage: "person.crop.circle")
        } description: {
            Text("찬양팀 Members 탭에 적힌 Google 계정으로 로그인하세요. 처음이면 로그인한 뒤 이 화면에서 명단에 올릴 수 있고, 시트를 아직 공유받지 못했으면 리더에게 보낼 요청이 나옵니다.")
        } actions: {
            VStack(spacing: 12) {
                Button("로그인") { AccountPrompter.shared.ask("팀 일정을 보려면") }
                    .buttonStyle(.borderedProminent)
                if let detail {
                    DisclosureGroup("자세히") {
                        Text(detail).multilineTextAlignment(.center)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 320)
                }
            }
        }
    }

    /// Under the account line, while the answering account is off the
    /// roster: the screen reads as a member's, and it is not one yet. In
    /// the bar, not the list — the list opens scrolled to the next service,
    /// past anything above it.
    @ViewBuilder
    private var joinBanner: some View {
        if case .notAMember = access, let email = team.actingEmail(auth: auth, planning: planning) {
            VStack(alignment: .leading, spacing: 6) {
                Label("아직 팀 명단에 없는 계정입니다 — 응답하고 찬양을 넣으려면 먼저 명단에 올리세요.",
                      systemImage: "person.crop.circle.badge.questionmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                joinActions(email: email, compact: true)
            }
            .padding(.top, 4)
        }
    }

    /// 명단에 올리기 · 명단에 있는 주소로 로그인 — and, when this account
    /// cannot write to the sheet, a message for the leader instead.
    @ViewBuilder
    private func joinActions(email: String, compact: Bool = false) -> some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 10))
        VStack(alignment: compact ? .leading : .center, spacing: 8) {
            layout {
                if team.isReadOnly {
                    ShareLink(item: Self.joinRequest(email: email, name: nil)) {
                        Label("리더에게 요청 보내기", systemImage: "paperplane")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("명단에 올리기") { askToJoin(email) }
                        .buttonStyle(.borderedProminent)
                }
                Button("다른 주소로 로그인") {
                    Task { await team.signInListedAccount(auth: auth, planning: planning) }
                }
                .buttonStyle(.bordered)
            }
            .controlSize(compact ? .small : .regular)
            if team.isReadOnly {
                Text("이 계정은 팀 시트를 편집할 수 없어 직접 올리지 못합니다. 리더가 시트를 이 주소와 공유하고 명단에 올려 주면 됩니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(compact ? .leading : .center)
            } else if let message = team.errorMessage {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(compact ? .leading : .center)
            }
            if !compact {
                NavigationLink("팀원 명단 보기") { MembersView() }
                    .font(.footnote)
            }
        }
    }

    private func askToJoin(_ email: String) {
        joiningEmail = email
        // The name the team calls them by is asked, not the Google
        // profile's 「Juyoung Kim」: every answer and part shows under it.
        joinName = ""
        askingJoinName = true
    }

    private func join() async {
        let name = joinName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let email = joiningEmail, let sheetId else { pendingAnswer = nil; return }
        await team.addMember(email: email, name: name, sheetId: sheetId)
        await team.load(sheetId: sheetId)
        let answer = pendingAnswer
        pendingAnswer = nil
        if let answer, !team.actingOffRoster(auth: auth, planning: planning) {
            await record(answer.status, for: answer.service)
        } else if !team.actingOffRoster(auth: auth, planning: planning) {
            Toast.shared.show("명단에 올렸습니다 — 이제 응답할 수 있습니다")
        }
    }

    /// What a member sends the leader to be let in: who, and the two
    /// things only the leader can do.
    static func joinRequest(email: String, name: String?) -> String {
        "찬양팀 시트에 저를 추가해 주세요.\n"
            + (name.map { "이름: \($0)\n" } ?? "")
            + "Google 주소: \(email)\n\n"
            + "1) 시트 › 공유에서 이 주소를 편집자로 추가\n2) Members 탭에 이름과 주소 추가"
    }

    /// Two different failures used to share one screen.
    ///
    /// "This token never asked for spreadsheets" and "Google refused this
    /// account on this sheet" need opposite fixes — grant a scope, or change
    /// who is asking — and the screen reported the first either way. Someone
    /// holding a perfectly granted token was told to re-grant it, which
    /// changes nothing and reads as the app being stuck.
    ///
    /// It also states what it knows: the account, whether the scope is
    /// actually on the token, which sheet, and Google's own words. A wrong
    /// account is the usual answer here and nothing on the screen used to
    /// say which account was being used.
    @ViewBuilder
    private var sheetTrouble: some View {
        let missingScope = auth.isSignedIn && !auth.canUseSheets
        ContentUnavailableView {
            Label(missingScope ? "시트 권한이 없습니다" : "시트를 열 수 없습니다",
                  systemImage: missingScope ? "lock.rotation" : "person.badge.key")
        } description: {
            if missingScope {
                Text("로그인할 때는 없던 권한입니다. 아래에서 허용하면 바로 열립니다.")
            } else {
                Text("팀 시트가 이 계정과 공유되어 있지 않습니다. 리더에게 내 Google 주소를 보내 시트를 공유받거나, 시트가 공유된 다른 계정으로 로그인하세요.")
            }
        } actions: {
            VStack(spacing: 10) {
                if missingScope {
                    Button("시트 권한 허용") {
                        Task {
                            let ok = await auth.requestScopes(
                                ["https://www.googleapis.com/auth/spreadsheets"]
                            )
                            if ok, let sheetId { await team.load(sheetId: sheetId) }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("다시 시도") {
                        Task { if let sheetId { await team.load(sheetId: sheetId) } }
                    }
                    .buttonStyle(.borderedProminent)

                    if let email = team.actingEmail(auth: auth, planning: planning) {
                        ShareLink(item: Self.joinRequest(email: email, name: nil)) {
                            Label("리더에게 공유 요청 보내기", systemImage: "paperplane")
                        }
                        .buttonStyle(.bordered)
                    }

                    Button("시트가 공유된 다른 계정으로 로그인") {
                        Task {
                            await planning.signIn()
                            team.configure(auth: auth, planning: planning)
                            if let sheetId { await team.load(sheetId: sheetId) }
                        }
                    }
                    .buttonStyle(.bordered)
                }

                // Incremental consent fails outright if the scope is not
                // listed on the OAuth consent screen, and a full re-login is
                // the only thing that then picks it up.
                Button("YouTube 계정 다시 로그인") {
                    Task {
                        auth.signOut()
                        await auth.signIn()
                        team.configure(auth: auth, planning: planning)
                        if let sheetId { await team.load(sheetId: sheetId) }
                    }
                }
                .buttonStyle(.bordered)

                // What a leader or I need to look into, out of a member's way.
                DisclosureGroup("자세히") {
                    VStack(spacing: 2) {
                        if let email = team.actingEmail(auth: auth, planning: planning) {
                            Text("응답 계정: \(email)")
                        }
                        Text("spreadsheets 권한: \(auth.canUseSheets ? "있음" : "없음")")
                        if let sheetId {
                            Text("시트: \(sheetId.prefix(10))…")
                        }
                        if let message = team.errorMessage {
                            Text(message).foregroundStyle(.orange)
                        }
                        if let message = planning.lastError {
                            Text(message).foregroundStyle(.orange)
                        }
                    }
                    .multilineTextAlignment(.center)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 320)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if team.services.count > 1 {
                Menu {
                    ForEach(team.services) { option in
                        Button {
                            expansion = .day(option.date)
                            opened = [Calendar.current.startOfDay(for: option.date)]
                            scrollTo?(option.date)
                        } label: {
                            // No image rather than an image named "": that
                            // one fails to load, and SwiftUI logged the
                            // failure with a backtrace for every service on
                            // every pass — work on the main thread as a
                            // scroll began.
                            let name = option.date.formatted(.dateTime.month().day()) + " " + option.title
                            if option.id == service?.id {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "calendar")
                }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let service, !team.plan(for: service).isEmpty {
                Button { live = service } label: {
                    Image(systemName: "play.square.stack")
                }
                .accessibilityLabel("라이브 진행")
            }
            if let url = teamSheetURL {
                Button { openURL(url) } label: { Image(systemName: "tablecells") }
                    .accessibilityLabel("찬양팀 Sheet 열기")
            }
            Button { showSettings = true } label: { Image(systemName: "gearshape") }
        }
    }

    // MARK: - Content

    /// Who is answering, pinned above the schedule.
    ///
    /// It used to be the first row of the list, where it scrolled away — and
    /// sat directly against the month heading in the same grey, so the two
    /// read as one indeterminate band. It is its own bar now, on the
    /// toolbar's material, with a rule under it.
    private var accountBar: some View {
            // Who is answering, and the way to change it, on one line.
            //
            // No heading above it and no instructions below it. "예배표"
            // named a list that is plainly a list of services, and the
            // sentence explaining that a row opens when you press it was
            // describing a chevron that already says so. A screen that
            // needs a caption is a screen to fix, not to caption.
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Group {
                    // The Signup 계정 — the one every answer and assignment
                    // here goes in under (ActingAccount) — by the name the
                    // team knows, and the address.
                    if let email = team.actingEmail(auth: auth, planning: planning) {
                        Text("응답: ").foregroundStyle(.secondary)
                            + Text(team.rosterName(for: email).map { "\($0) · " } ?? "")
                            + Text(email)
                    } else {
                        Text("로그인 없이 보는 중 · 읽기 전용").foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)

                if team.actingEmail(auth: auth, planning: planning) == nil {
                    Button { AccountPrompter.shared.ask("응답하거나 순서를 고치려면") } label: {
                        Text("로그인")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                } else {
                Menu {
                    // Both addresses on the roster: which one answers is
                    // the person's to say.
                    if team.bothOnRoster(auth: auth, planning: planning) {
                        let current = team.actingKind(auth: auth, planning: planning)
                        Section("응답 계정") {
                            ForEach([ActingAccount.main, .archive], id: \.self) { kind in
                                Button {
                                    team.chooseActing(kind, auth: auth, planning: planning)
                                } label: {
                                    let address = (kind == .archive ? planning.email : auth.email) ?? ""
                                    if current == kind { Label(address, systemImage: "checkmark") } else { Text(address) }
                                }
                            }
                        }
                    }
                    // Answering as an address not on the roster: the way
                    // to the listed one, said as that.
                    if team.actingOffRoster(auth: auth, planning: planning) {
                        Button {
                            Task { await team.signInListedAccount(auth: auth, planning: planning) }
                        } label: {
                            Label("명단에 있는 다른 계정으로 로그인", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    }
                    if planning.isSignedIn {
                        Button("교회 계정 연결 해제") {
                            planning.signOut()
                            team.configure(auth: auth, planning: planning)
                        }
                    } else if !team.actingOffRoster(auth: auth, planning: planning) {
                        Button("교회 계정 연결 (Drive)") {
                            Task {
                                await planning.signIn()
                                team.configure(auth: auth, planning: planning)
                                if let id = TeamSheetSource.current {
                                    await team.load(sheetId: id)
                                }
                            }
                        }
                    }
                } label: {
                    // Tinted, not systemBackground: on a dark row that
                    // fill is the same colour as what is behind it, and
                    // the chip read as plain text rather than as
                    // something to press.
                    Text("계정 변경")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                }
                .buttonStyle(.plain)
                }

                Spacer(minLength: 0)

                // 워크플로 점검, at the end of this line rather than a line
                // of its own: pinned, because the warnings sit at the top of
                // the list and the list opens scrolled past them.
                if let counts = sheetHealthCounts {
                    Button { showHealth = true } label: {
                        Label(counts, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(counts.contains("문제") ? .red : .orange)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("워크플로 점검: \(counts)")
                }
            }
            .font(.caption)

            if let message = planning.lastError {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            joinBanner
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Songs the sheet holds but nothing can read.
    ///
    /// Shown at the very top, before the schedule, because what it
    /// describes is songs MISSING from that schedule — and a warning below a
    /// list of services is read as being about the last of them.
    @ViewBuilder
    private var damagedRowsWarning: some View {
        if !team.damagedSongRows.isEmpty, let sheetId {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("시트에 칸이 밀린 찬양 \(team.damagedSongRows.count)곡이 있습니다",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Songs 탭 \(rowList)번 줄의 내용이 오른쪽으로 \(team.damagedSongRows.first?.shift ?? 0)칸 밀려 있어서 콘티에 보이지 않습니다. 내용은 그대로 남아 있으니 제자리로 옮기면 됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        Task {
                            repairing = true
                            if let failure = await team.repairDamagedSongRows(sheetId: sheetId) {
                                pushNote = failure
                            }
                            repairing = false
                        }
                    } label: {
                        if repairing {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("제자리로 옮기기", systemImage: "arrow.left.to.line")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(repairing || team.isReadOnly)
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// The same song more than once on a service.
    @ViewBuilder
    private var duplicateSongsWarning: some View {
        if !team.duplicateSongs.isEmpty, let sheetId {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("같은 곡이 두 번 이상 들어간 줄이 \(team.duplicateSongs.rows.count)개 있습니다",
                          systemImage: "square.on.square")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Songs 탭 \(team.duplicateSongs.rows.map(String.init).joined(separator: ", "))번 줄은 같은 날 같은 영상이 이미 위에 있습니다. 정리하면 처음 것만 남기고 이 줄들을 비운 뒤, 그 예배의 순서를 1번부터 다시 매깁니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        Task {
                            repairing = true
                            if let failure = await team.repairDuplicateSongs(sheetId: sheetId) {
                                pushNote = failure
                            } else {
                                Toast.shared.show("중복된 곡을 정리했습니다")
                            }
                            repairing = false
                        }
                    } label: {
                        if repairing {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("중복 정리", systemImage: "wand.and.stars")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(repairing || team.isReadOnly)
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// What 워크플로 점검 says needs attention, as SheetHealthView shows it.
    private var attention: [SheetAudit.Finding] {
        SheetAudit.needsAttention(
            team.audit(accounts: SheetHealthView.accounts(auth: auth, planning: planning)))
    }

    /// "점검 · 문제 1 · 확인 2", or nil when clean — short enough to sit at
    /// the end of the account line.
    private var sheetHealthCounts: String? {
        // Not for a newcomer to fix: signed out or off the roster, the
        // sign-in and the join line are the way on, and a red 「문제」 on a
        // first look read as the app being broken. A member who is not a
        // leader sees only what stops the team, not tidying.
        guard let email = team.actingEmail(auth: auth, planning: planning),
              !team.actingOffRoster(auth: auth, planning: planning) else { return nil }
        var found = attention
        if team.hasLeaderColumn, !team.isLeader(email: email) { found = found.filter { $0.severity == .problem } }
        guard !found.isEmpty else { return nil }
        let problems = found.filter { $0.severity == .problem }.count
        let warnings = found.count - problems
        var parts: [String] = []
        if problems > 0 { parts.append("문제 \(problems)") }
        if warnings > 0 { parts.append("확인 \(warnings)") }
        return "점검 · " + parts.joined(separator: " · ")
    }

    private var rowList: String {
        let rows = team.damagedSongRows.map(\.row)
        guard let first = rows.first, let last = rows.last else { return "" }
        // A contiguous run reads as a range; anything else as a list.
        return rows == Array(first...last) && rows.count > 2
            ? "\(first)–\(last)" : rows.map(String.init).joined(separator: ", ")
    }

    /// The way out to the sheet itself.
    ///
    /// The app deliberately does not cover everything the sheet can do —
    /// adding a service, renaming a role, fixing a date typed wrong — and
    /// without a door to it the answer to all of those was "find the URL
    /// somewhere else". It is the same document either way; this is the
    /// team's own planner, and editing it in Sheets is not a fallback.
    @ViewBuilder
    private var sheetLinkSection: some View {
        if TeamSheetSource.current != nil || ChurchSheetSource.current != nil {
            Section {
                if let url = teamSheetURL {
                    HStack {
                        Button { openURL(url) } label: {
                            Label("찬양팀 Sheet", systemImage: "tablecells")
                        }
                        Spacer()
                        // Only when it would change something: a header
                        // left unfrozen, a colour rule missing. Asked, not
                        // done — it changes how a shared document looks for
                        // everyone, so the person pressing it should know.
                        if team.sheetNeedsTidy || tidying, !team.isReadOnly {
                            Button { confirmTidy = true } label: {
                                // Not a Label: in a list row it takes the
                                // row's icon column and spreads apart.
                                HStack(spacing: 4) {
                                    Image(systemName: "paintbrush")
                                    Text(tidying ? "정리하는 중" : "보기 좋게 정리")
                                }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Capsule().fill(Color.accentColor))
                            }
                            .disabled(tidying)
                        }
                    }
                    .buttonStyle(.borderless)
                    .task(id: sheetId) {
                        if let sheetId { await team.checkTidy(sheetId: sheetId) }
                    }
                }
                // Every chart the team has put up, in Drive: the shared 콘티
                // folder, which everyone sees. The folder this account's own
                // uploads go to holds only its own, so it is the fallback.
                if let url = ContiFolder.folderURL ?? DriveClient.folderURL {
                    Button { openURL(url) } label: {
                        Label("악보 Archive", systemImage: "archivebox")
                    }
                }
                // The charts for one song, when the team keeps them together
                // in the shared drive (설정 › 곡별 악보 폴더).
                if let url = MusicSheetFolder.url {
                    Button { openURL(url) } label: {
                        Label(MusicSheetFolder.name ?? "곡별 악보 폴더", systemImage: "folder")
                    }
                }
                if let url = ChurchSheetSource.url {
                    Button { openURL(url) } label: {
                        Label([AppSecrets.churchName, "예배 정보 Sheet"].compactMap { $0 }.joined(separator: " "),
                              systemImage: "building.columns")
                    }
                    if let problem = team.churchSheetProblem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                // Always reachable, so "is everything set up right?" has an
                // answer even when the answer is yes.
                Button { showHealth = true } label: {
                    HStack {
                        Label("워크플로 점검", systemImage: "stethoscope")
                        Spacer()
                        let count = attention.count
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(.orange))
                        }
                    }
                }
            } footer: {
                Text("시트에서 바꾼 내용은 이 화면을 아래로 당겨 새로 고치면 반영됩니다.")
            }
            .alert("팀 시트를 정리할까요?", isPresented: $confirmTidy) {
                Button("정리하기") {
                    guard let sheetId else { return }
                    Task {
                        tidying = true
                        tidyNote = await team.tidySheet(sheetId: sheetId)
                        tidying = false
                    }
                }
                Button("취소", role: .cancel) {}
            } message: {
                Text("모양만 바꿉니다. 탭마다 머리글 고정·굵게, 이번 주 줄 강조, 지난 날짜 흐리게, 응답(가능·미정·어려움·자리비움)에 색을 입힙니다. 내용은 하나도 바뀌거나 지워지지 않고, 여러 번 눌러도 규칙이 겹쳐 쌓이지 않습니다.")
            }
            .alert("시트 정리", isPresented: .constant(tidyNote != nil)) {
                Button("확인") { tidyNote = nil }
            } message: {
                Text(tidyNote ?? "")
            }
        }
    }

    private var teamSheetURL: URL? {
        sheetId.flatMap { URL(string: "https://docs.google.com/spreadsheets/d/\($0)/edit") }
    }

    private func content() -> some View {
        ScrollViewReader { proxy in
            List {
                // One list, and nothing above it. The date and the 순서 used
                // to sit in their own block at the top, describing whichever
                // service was selected far below — so the schedule read as
                // a second, unrelated screen and selecting a row changed
                // something off screen. Every service is now a row that opens
                // where it is, and the next one is open to begin with.
                damagedRowsWarning
                duplicateSongsWarning
                assignmentBanner

                // Read from the copy kept on the device: said, with when.
                if let since = team.offlineSince {
                    Section {
                        Label("\(since.formatted(.dateTime.month().day().hour().minute()))에 받아 둔 시트를 보여 줍니다 — 새로 받는 중이거나 인터넷에 연결되지 않았습니다. 악보는 이 기기에 받아 둔 것이 열립니다.",
                              systemImage: "wifi.slash")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                scheduleSection

                if let message = team.errorMessage {
                    Section { Text(message).font(.caption).foregroundStyle(.orange) }
                }

                sheetLinkSection
            }
            // The section lost its header and kept the header's space, so the
            // list started with a band of nothing under the navigation title.
            // Plain, not grouped. The grouped style insets every row and
            // rounds the first and last of a section — which on a schedule
            // whose rows carry no card of their own meant side margins that
            // looked like a second container, and a month label wearing a
            // rounded top edge as if it were the start of one.
            .listStyle(.plain)
            .listSectionSpacing(.compact)
            .safeAreaInset(edge: .top, spacing: 0) { accountBar }
            .onAppear {
                scrollTo = { id in proxy.scrollTo(id, anchor: .top) }
                // Land on the next service, not on the oldest one.
                //
                // With past weeks above, opening the tab would otherwise
                // start months back. This is the one scroll the screen does:
                // tapping a row still opens it where it sits, because moving
                // the page under a finger that just pressed something is the
                // thing that was wrong before.
                guard !didLandOnUpcoming, let next = team.upcoming else { return }
                didLandOnUpcoming = true
                proxy.scrollTo(Calendar.current.startOfDay(for: next.date),
                               anchor: .top)
            }
        }
    }

    // MARK: - Order of service

    /// 설교제목 and 헌신찬양, as the church office wrote them.
    ///
    /// Said to come from the church sheet, because it does: nobody on the
    /// worship team can change these from here, and a line that looks
    /// editable but is not is worse than one that says where to go. Absent
    /// entirely when the office has not filled the week in — which is the
    /// normal state of a service three weeks out, and not an error.
    @ViewBuilder
    private func churchNoteBlock(_ service: TeamService) -> some View {
        if let note = team.churchNote(for: service) {
            VStack(alignment: .leading, spacing: 3) {
                if let sermon = note.sermonTitle {
                    churchNoteLine("설교", sermon)
                }
                if let passage = note.passage {
                    churchNoteLine("본문", passage)
                }
                if let preacher = note.preacher {
                    churchNoteLine("설교자", preacher)
                }
                if let song = note.dedicationSong {
                    churchNoteLine("헌신찬양", song)
                }
                if let prayer = note.offeringPrayer {
                    churchNoteLine("헌금기도", prayer)
                }
                Text("\([AppSecrets.churchName, "예배 정보 Sheet"].compactMap { $0 }.joined(separator: " "))에서 가져옴")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                churchApplyRow(service)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
        }
    }

    struct SongInfoTarget: Identifiable {
        let service: TeamService
        let item: PlanItem
        var id: String { service.id + "|" + item.id }
    }

    private func songInfoSheet(_ target: SongInfoTarget) -> some View {
        let (service, item) = (target.service, target.item)
        let hasCharts = songVersions(service)[item.title]?.isEmpty == false
        let made = hasCharts ? nil : existingSheet(forTitle: item.title)
        // The sheet goes first; a cover asked for while it is still
        // closing does not come up.
        func after(_ action: @escaping () -> Void) {
            songInfo = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: action)
        }
        return SongInfoSheet(
            item: item,
            churchPrayer: team.churchNote(for: service)?.offeringPrayer,
            // Changed only by those playing in it, as the store checks.
            canEdit: canEditSongs && team.mayEditConti(service),
            onSignIn: team.isGuest && !canEditSongs ? { after { AccountPrompter.shared.ask("곡을 고치려면") } } : nil,
            onOpenChart: hasCharts
                ? { after { openStand(service, startSong: item.title) } }
                : made.map { chart in { after { openChart = chart } } },
            onPlay: item.videoId.map { id in { songInfo = nil; play(item, in: service, videoId: id) } },
            onSave: { title, key, role, form, span in
                guard let sheetId else { return "팀 시트가 연결되어 있지 않습니다." }
                let failure = await team.editPlanSong(item, in: service, title: title,
                                                      key: key.isEmpty ? nil : key, role: role,
                                                      form: .some(form), span: span, sheetId: sheetId)
                if failure == nil { songInfo = nil }
                return failure
            },
            onCancel: { songInfo = nil })
    }

    /// 곡 정보 opened from the stand, over it — 「진행 고치기」 where the
    /// 진행 is read. Only for whoever can change the song.
    private func standSongInfo(_ service: TeamService) -> (String, @escaping () -> Void) -> AnyView? {
        { song, dismiss in
            guard canEditSongs, team.mayEditConti(service),
                  let item = team.plan(for: service).first(where: { $0.kind == .song && PlanSongTitle.sameSong($0.title, song) })
            else { return nil }
            return AnyView(SongInfoSheet(
                item: item,
                churchPrayer: team.churchNote(for: service)?.offeringPrayer,
                canEdit: true,
                editsForm: true,
                onSuggestForm: { url, report in await suggestForm(url, for: item, in: service, report: report) },
                onSave: { title, key, role, form, span in
                    guard let sheetId else { return "팀 시트가 연결되어 있지 않습니다." }
                    let failure = await team.editPlanSong(item, in: service, title: title,
                                                          key: key.isEmpty ? nil : key, role: role,
                                                          form: .some(form), span: span, sheetId: sheetId)
                    if failure == nil { dismiss() }
                    return failure
                },
                onCancel: dismiss))
        }
    }

    /// 「녹음에서 진행 제안」: the song's chart, as chosen for this service,
    /// read into its 코드표 the way the stand reads it (and kept on the
    /// device the same way), then the recording followed through it.
    private func suggestForm(_ url: URL, for item: PlanItem, in service: TeamService,
                             report: @escaping @Sendable (Double, String) -> Void) async -> RecordingForm.Outcome {
        var chart: [FormSuggestion.ChartSection] = []
        if let versions = songVersions(service)[item.title],
           let chosen = pick(versions, scope: ContiChoice.scope(service), song: item.title) {
            report(0, "악보 읽는 중…")
            let model = ScoreStandModel()
            await model.load(chosen)
            var waited = 0
            while model.states[chosen.id]?.isReady != true, model.states[chosen.id]?.failure == nil, waited < 600 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            await model.ensureRead(chosen)
            await model.loadChart(chosen)
            if let systems = model.charts[chosen.id], let state = model.states[chosen.id] {
                chart = RecordingForm.chart(from: model.chordPro(chosen, systems: systems, state: state))
            }
        }
        return await RecordingForm.suggest(url: url, title: item.title, chart: chart, report: report)
    }

    /// What the church sheet says that the 순서 lacks, put in on a tap —
    /// never by itself: the team sheet is written from a button.
    @ViewBuilder
    private func churchApplyRow(_ service: TeamService) -> some View {
        let pending = team.churchPending(for: service)
        if !pending.isEmpty, !team.isReadOnly, team.mayEditConti(service), !hasHappened(service), let sheetId {
            let parts = [pending.dedication.map { "헌신찬양 「\($0)」" }, pending.prayer.map { "헌금기도 \($0)" }]
                .compactMap { $0 }
            Button {
                applyingChurch = service.id
                Task {
                    churchApplied[service.id] = await team.applyChurchNote(to: service, sheetId: sheetId)
                    applyingChurch = nil
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc")
                    Text("순서에 넣기: " + parts.joined(separator: " · "))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if applyingChurch == service.id { ProgressView().controlSize(.small) }
                }
                .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(applyingChurch != nil)
            .padding(.top, 2)
        } else if pending.prayerWithoutSong, !hasHappened(service) {
            Text("헌금 찬양을 정하면 헌금기도자도 넣을 수 있습니다.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if let done = churchApplied[service.id] {
            Text(done).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func churchNoteLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            Text(value)
                .font(.footnote)
                .textSelection(.enabled)
        }
    }

    /// What a service row shows when it is open: the 순서, and the things
    /// you do with it. A plain stack rather than a Section, because it now
    /// lives inside a row instead of being a screen of its own.
    @ViewBuilder
    private func serviceDetail(_ service: TeamService) -> some View {
        let items = team.plan(for: service)
        let times = TeamStore.startTimes(for: items, from: serviceStart(service))
        let total = items.compactMap(\.minutes).reduce(0, +)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("순서").font(.caption.weight(.semibold))
                Spacer()
                if total > 0 {
                    // The number a leader is actually watching.
                    Text("\(total)분")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.secondary)

            if let notes = service.notes {
                Text(notes).font(.footnote).foregroundStyle(.secondary)
            }

            churchNoteBlock(service)

            if items.isEmpty {
                Text(!team.isReadOnly && team.mayEditConti(service)
                     ? "아직 순서가 없습니다. 아래 「순서 추가 및 조정」에서 한 줄씩 더하거나, 재생목록으로 찬양을 한 번에 채울 수 있습니다."
                     : "아직 순서가 없습니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    // Swipe a line out of the 순서.
                    //
                    // .swipeActions is a List feature and these rows live in
                    // a VStack inside a row of the schedule, so it does
                    // nothing here — the same reason the player's queue
                    // needed this. Never a full swipe: removing a song from
                    // Sunday by brushing the screen is not a mistake worth
                    // allowing, so the button has to be tapped.
                    // Only for whoever may change this 콘티 (mayEditConti),
                    // and not a service already held: the swipe took
                    // songs off for anyone, past Sundays too (audit).
                    if !team.isReadOnly, team.mayEditConti(service), !hasHappened(service) {
                        SwipeToRemoveRow {
                            Task { await removeItem(item, from: service) }
                        } content: {
                            planRow(item, startsAt: times[item.id], in: service)
                        }
                    } else {
                        planRow(item, startsAt: times[item.id], in: service)
                    }
                }

            }

            // Songs from a 콘티 someone else made, not yet confirmed.
            let unconfirmed = items.filter { $0.kind == .song && ToConfirm.isMarked($0.notes) }
            if !unconfirmed.isEmpty {
                HStack(spacing: 10) {
                    Label("받은 콘티에서 온 곡 \(unconfirmed.count)곡이 확인 중입니다", systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                    Spacer(minLength: 0)
                    if canImportConti(service) {
                        if confirming {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("모두 확인") { Task { await confirmAll(unconfirmed, in: service) } }
                                .font(.footnote.weight(.semibold))
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }

            // 「이어 듣기」 is with the 콘티 and 전체 악보 buttons, under the
            // songs (listenButton). A song's own ▶ plays the set from that
            // song on, too.

            servicePDFRow(service)

            // Then one button for adding, moving and removing lines — a
            // line added at the end is usually moved next. Filling from a
            // playlist lives inside it too (user, 2026-10-31): all of
            // choosing the songs in one place.
            // Only for those playing in it, as 콘티에 추가 (mayEditConti).
            if !team.isReadOnly, team.mayEditConti(service) {
                Button {
                    // Asked here, before the sheet: a sign-in cannot come up
                    // over a sheet that is already open.
                    if team.ensureAccount("순서를 추가하거나 고치려면") { reordering = service }
                } label: {
                    Label("순서 추가 및 조정", systemImage: "list.bullet.indent")
                }
                .buttonStyle(.borderless)
            } else if !team.isReadOnly, !hasHappened(service) {
                // Said, not just hidden: a member who has not answered
                // looked for the button and found nothing.
                Label(team.contiClosedReason(inPrep: true), systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // The fill runs here, after 순서 추가 및 조정 has closed: what
            // was written is said under the 순서.
            if isPushing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("재생목록에서 찬양을 채우는 중…").font(.caption).foregroundStyle(.secondary)
                }
            }
            // For the team's chat: who is on what, what is still open, who
            // has not answered, and the sheet for anyone without the app.
            if Self.sendsRoster {
                Button {
                    SharePresenter.present(items: [rosterText(service)])
                } label: {
                    Label("배정표 보내기", systemImage: "paperplane")
                }
                .buttonStyle(.borderless)
            }
            // The 콘티 as the short paragraph the team passes around: the
            // songs with their keys, the 헌금·헌신 찬양, the rehearsal.
            if items.contains(where: { $0.kind == .song }) {
                Button {
                    summary = ContiSummaryDraft(text: summaryText(service))
                } label: {
                    Label("순서 요약 보내기", systemImage: "text.alignleft")
                }
                .buttonStyle(.borderless)
            }

            // The other way: the 콘티 written out to a playlist, so the set
            // can be listened through in YouTube.
            if items.contains(where: { $0.kind == .song && $0.videoId != nil }) {
                Button {
                    exportingTo = service
                } label: {
                    Label("재생목록으로 내보내기", systemImage: "square.and.arrow.up")
                }
            }

            if let note = pushNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }

            Group {
                if team.hasPlanTab {
                    Text("시작 시각은 \(Self.clockFormatter.string(from: serviceStart(service)))을 기준으로 계산합니다. 길이를 적지 않은 순서는 시계를 넘기지 않으므로 그 뒤는 대략적인 값입니다.")
                } else {
                    Text("지금은 Songs 탭의 찬양만 보여 주고 있습니다. 시트에 Plan 탭이 있으면 기도·설교·광고까지 시간과 함께 나옵니다.")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    /// The time the sheet gives, which is the only reliable source.
    ///
    /// This used to guess 11:00 and look for a time in the title. The team's
    /// own planner has a Time column and uses four different ones — 주일예배
    /// at 11:30, 금요 Worship at 7:30 PM, 팀연습 at 9:30 AM — so the guess
    /// was wrong for almost every row.
    private func serviceStart(_ service: TeamService) -> Date { service.start() }

    static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "a h:mm"
        return f
    }()

    /// This song's chart, one tap away and the only 악보 mark on the row:
    /// the charts put up for it, on the stand — or, when nobody has put one
    /// up, the 코드표 the app made by listening. With neither, 「악보 추가」:
    /// found on the web or put up from the phone, in one menu. 📎 beside it
    /// is the song's files and memo; 전체 악보 under the 순서 opens the
    /// whole set.
    ///
    /// It used to be five marks — this button, 「악보 G」 under the title,
    /// a green 「악보」 for the app's 코드표, 🔍 and a counted 📎 — which
    /// read as five different things about one chart.
    @ViewBuilder
    private func chartButton(_ item: PlanItem, in service: TeamService) -> some View {
        let versions = songVersions(service)[item.title] ?? []
        let uploaded = !versions.isEmpty
        // A chart played from before is a chart: the same chip as this
        // week's (user, 2026-10-30) — the stand opens on it, and the search
        // for another is in 📎.
        let earlierOnly = uploaded && versions.allSatisfy { $0.earlierDay != nil }
        let made = uploaded ? nil : existingSheet(forTitle: item.title)
        if uploaded || made != nil {
            // The key the chart was last shown in, only when it is not the
            // 순서's: a chart left in the wrong key is caught before Sunday.
            let off = uploaded ? offKey(item, versions: versions, in: service) : nil
            let tint = off == nil ? Color.accentColor : .orange
            Button {
                if uploaded { openSongStand(service, song: item.title) } else { openChart = made }
            } label: {
                // Not a Label: in a list row it takes the row's icon column.
                // The word on iPad; a phone gives the title the width.
                ChartBadge(text: [isWide ? "악보" : nil, off].compactMap { $0 }.joined(separator: " "),
                           systemImage: "music.note.list", tint: tint)
                .frame(minHeight: Self.rowButtonHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(tint)
            .accessibilityLabel("\(PlanSongTitle.split(item.title).title) \(earlierOnly ? "지난 악보" : "악보") 보기"
                                + (off.map { ", 악보는 \($0) 키" } ?? ""))
        } else {
            // No chart yet — often, for a song just added to the 콘티: the
            // next step, found or put up. Dashed, as a place still empty;
            // a chart there is a filled chip.
            AttachmentMenu(service: service, song: item.title, sheetId: sheetId,
                           channel: channelTitle(forVideo: item.videoId),
                           published: sheetLinks(forVideo: item.videoId),
                           finds: ScoreDestination(service: service, song: item.title, key: item.key),
                           addsChart: true, videoId: item.videoId) {
                ChartBadge(text: isWide ? "악보 추가" : "", systemImage: "plus", tint: .accentColor, dashed: true)
                    .frame(minHeight: Self.rowButtonHeight)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("\(PlanSongTitle.split(item.title).title) 악보 추가: 웹에서 찾기 또는 사진·파일 올리기")
            .environmentObject(team)
            .environmentObject(auth)
            .environmentObject(planning)
        }
    }

    /// The key the song's chart was last shown in, when it differs from the
    /// key the 순서 gives it.
    private func offKey(_ item: PlanItem, versions: [ScoreStandItem], in service: TeamService) -> String? {
        guard let planned = item.key, let chartKey = chartKey(for: item, versions: versions, in: service) else { return nil }
        let chartRoot = ScoreRecognition.keyRoot(chartKey.replacingOccurrences(of: "♭", with: "b")
            .replacingOccurrences(of: "♯", with: "#"))
        return ScoreRecognition.keyRoot(planned) == chartRoot ? nil : chartKey
    }

    /// 「🎁 홍길동 형제님」 (the 헌금송 and who prays) or 「헌신찬양」, to follow
    /// the title and key.
    private func songRole(_ item: PlanItem) -> Text {
        guard item.kind == .song else { return Text("") }
        let offering = item.offering
        var out = Text("")
        if offering.isOffering {
            // The gift is the 헌금송; beside it, who prays.
            out = Text("\(out)   \(Image(systemName: "gift")) \(offering.prayer ?? "헌금송")")
        }
        if DedicationNote.isDedication(notes: item.notes, orderLabel: item.orderLabel) {
            out = Text("\(out)   헌신찬양")
        }
        return out.font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
    }

    /// 「지난주」 beside the title: sung the week before (sungLastWeek), said
    /// before the 콘티 goes out so a repeat is a choice.
    private func lastWeekMark(_ item: PlanItem, in service: TeamService) -> Text {
        guard team.sungLastWeek(item, in: service) else { return Text("") }
        return Text("   지난주").font(.caption.weight(.semibold)).foregroundStyle(.orange)
    }

    /// The notes less the 헌금송 and 헌신찬양 marks and the 진행 (shown on
    /// the 악보, not on the 순서 line), or nil when that is all they held.
    static func notesWithoutMarks(_ item: PlanItem) -> String? {
        guard var rest = SongForm.read(notes: ToConfirm.without(item.offering.rest)).rest else { return nil }
        rest = rest.replacingOccurrences(of: #"헌신\s*찬양"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·,/|-")))
        return rest.isEmpty ? nil : rest
    }

    /// Who leads the song, then which recording: one quiet line.
    private func songDetails(person: String?, details: [String]) -> Text? {
        let rest = details.joined(separator: " · ")
        switch (person, rest.isEmpty) {
        case (nil, true): return nil
        case (let person?, true): return Text(person).foregroundStyle(.secondary)
        case (nil, false): return Text(rest).foregroundStyle(.tertiary)
        case (let person?, false):
            return Text("\(Text(person).foregroundStyle(.secondary))  \(Text(rest).foregroundStyle(.tertiary))")
        }
    }

    /// A song plays as the 콘티: every song of the service in order,
    /// starting here — next and previous go through the set, as in a
    /// playlist. Anything else plays alone.
    private func play(_ item: PlanItem, in service: TeamService, videoId id: String) {
        if item.kind == .song {
            // Each from where its link begins (PlanItem.playable).
            let songs = team.plan(for: service).filter { $0.kind == .song && $0.videoId != nil }
            let start = songs.firstIndex { $0.id == item.id } ?? 0
            host.play(queue: songs.compactMap(\.playable), startIndex: start, purpose: .worship, curated: true)
        } else {
            host.play(queue: [PlayableVideo(id: id, title: item.title, start: item.startSeconds,
                                            end: item.endSeconds)], startIndex: 0)
        }
    }

    private func planRow(_ item: PlanItem, startsAt: Date?,
                         in service: TeamService) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                if let startsAt {
                    Text(Self.clockFormatter.string(from: startsAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(item.kind == .song ? Color.accentColor : .secondary)
                }
                if let minutes = item.minutes {
                    Text("\(minutes)분")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 54, alignment: .trailing)

            Image(systemName: item.kind.symbolName)
                .font(.caption)
                .foregroundStyle(item.kind == .song ? Color.accentColor : .secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 3) {
                // A song as the song: its title and key first, then who
                // leads it and which recording — the hymn number, the team,
                // the year — one quiet line under it (PlanSongTitle).
                if item.kind == .song {
                    let parts = PlanSongTitle.split(item.title, channel: channelTitle(forVideo: item.videoId))
                    // The key it is played in, right after the title: what
                    // a player looks for first. One text, so on a phone the
                    // key wraps with the title rather than squeezing it.
                    let key = item.key.map {
                        Text("  \(ChordDisplay.signed($0))").font(.subheadline.weight(.bold)).foregroundStyle(Color.accentColor)
                    } ?? Text("")
                    // What the song is for — 헌금송 and who prays, 헌신찬양 —
                    // right after the key, in the same text: a line of its
                    // own pushed every 순서 down for two words. Changed in
                    // 곡 정보, which the title opens.
                    Text("\(Text(parts.title).font(.subheadline.weight(.medium)))\(key)\(songRole(item))\(toConfirmMark(item))\(lastWeekMark(item, in: service))")
                        .fixedSize(horizontal: false, vertical: true)
                    // 「4:58부터」, 「4:58–6:10」: its link is a part of the video.
                    let span = YouTubeID.spanText(start: item.startSeconds, end: item.endSeconds)
                    let details = songDetails(person: item.person,
                                              details: (parts.hymn.map { ["찬송가 \($0)장"] } ?? []) + parts.meta
                                                  + (span.map { [$0] } ?? []))
                    if let details { details.font(.caption2).lineLimit(1) }
                } else {
                    Text(item.title).font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item.kind != .song {
                    HStack(spacing: 6) {
                        Text(item.kind.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let key = item.key {
                            Text(ChordDisplay.signed(key)).font(.caption.weight(.semibold)).foregroundStyle(.tint)
                        }
                        if let person = item.person {
                            Text(person).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                // A song's notes show without the marks they carry — those
                // are beside the title (songRole).
                if let notes = item.kind == .song ? Self.notesWithoutMarks(item) : item.notes {
                    Text(notes).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                // The team's memo for the song, from any Sunday it was sung.
                if item.kind == .song, let memo = team.memo(for: item.title) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "note.text")
                        Text(memo.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
            }
            // A song's title opens 곡 정보: its chart and recording a tap
            // away, and its title, key and 헌금송 / 헌신찬양 to correct. The
            // 악보 chip and ▶ beside it still open the chart and play it.
            .contentShape(Rectangle())
            .onTapGesture {
                guard item.kind == .song else { return }
                songInfo = SongInfoTarget(service: service, item: item)
            }

            Spacer(minLength: 0)

            if item.kind == .song { chartButton(item, in: service) }

            // Songs only. 악보 belong to a song; a 대표기도 or a 광고 line
            // has nothing to attach, and a clip on every row turned the
            // 순서 into a column of identical icons.
            //
            // Plain whatever is attached: the 악보 button beside it says
            // whether there is a chart. This is the song's files and memo —
            // versions to open or take off, pages to join — so grey, not
            // the yellow of the chip and ▶: `.secondary` there was the
            // yellow's own lighter shade, and read as a second 악보 button.
            if item.kind == .song {
                let madeChart = existingSheet(forTitle: item.title)
                AttachmentMenu(service: service, song: item.title, sheetId: sheetId,
                               channel: channelTitle(forVideo: item.videoId),
                               published: sheetLinks(forVideo: item.videoId),
                               finds: ScoreDestination(service: service, song: item.title, key: item.key),
                               appChart: madeChart.map { chart in { openChart = chart } }) {
                    Image(systemName: "paperclip")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .frame(minWidth: 30, minHeight: Self.rowButtonHeight)
                        .contentShape(Rectangle())
                }
                .environmentObject(team)
                .environmentObject(auth)
                .environmentObject(planning)
            }

            if let id = item.videoId {
                Button {
                    play(item, in: service, videoId: id)
                } label: {
                    Image(systemName: "play.circle.fill").font(.title3)
                        .frame(width: Self.playColumn, height: Self.rowButtonHeight)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 3)
    }


    /// The channel a 순서 song's video came from, when the app has seen it —
    /// it names the team, which decides the 악보 menu's official store.
    private func channelTitle(forVideo id: String?) -> String? {
        guard let id else { return nil }
        let descriptor = FetchDescriptor<CachedVideo>(predicate: #Predicate { $0.videoId == id })
        return (try? modelContext.fetch(descriptor))?.first?.channelTitle
    }

    /// Chart links the upload's own description gives — the team's official
    /// 악보 — when the video is cached; the player shows the same ones.
    private func sheetLinks(forVideo id: String?) -> [SheetMusicLink] {
        guard let id else { return [] }
        let descriptor = FetchDescriptor<CachedVideo>(predicate: #Predicate { $0.videoId == id })
        guard let description = (try? modelContext.fetch(descriptor))?.first?.descriptionText else { return [] }
        return WorshipSetParser.sheetMusicLinks(description)
    }

    /// The key the song's chart was last shown in on the stand — the
    /// version the stand and the 콘티 play (ContiChoice), not whichever of
    /// its charts happens to have a key kept. A key kept before keys went
    /// by the stand's item is the whole file's, read for a chart alone.
    private func chartKey(for item: PlanItem, versions: [ScoreStandItem], in service: TeamService) -> String? {
        guard let chosen = pick(versions, scope: ContiChoice.scope(service), song: item.title) else { return nil }
        return ScoreKeyStore.key(for: chosen.id)
            ?? (chosen.pages == nil ? ScoreKeyStore.key(for: chosen.attachment.fileId) : nil)
    }

    /// One document for the Sunday: the 순서, then every 악보 behind it.
    ///
    /// On a music stand you want one thing to swipe through, not eleven
    /// links. Rebuilt rather than cached, because the attachments change
    /// right up to Saturday night and a stale PDF is worse than none — the
    /// whole point is that whoever opens it has the current one.
    @ViewBuilder
    private func servicePDFRow(_ service: TeamService) -> some View {
        // The 순서표 + 원래 키 악보 PDF, by its name — not a 콘티 vN made on
        // the stand, which is the app's own too but a 콘티 version.
        let built = team.attachments(for: service).first { $0.belongsToService && $0.name.hasSuffix("-콘티.pdf") }
        // Charts of songs in the 순서: one whose song was taken out is no
        // part of the set any more.
        let planSongs = team.plan(for: service).filter { $0.kind == .song }.map(\.title)
        let pieces = team.attachments(for: service).filter { chart in
            !chart.belongsToService && planSongs.contains { PlanSongTitle.sameSong($0, chart.song) }
        }
        let contis = team.contis(for: service)
        let stand = standItems(service)

        // Two choices, on the right under the songs and drawn like
        // each song's 악보: the service's 콘티 — every version, the folder,
        // the ways to add or make one — and the whole set on the stand.
        if !team.plan(for: service).contains(where: { $0.kind == .song }) {
            // No songs yet: the 콘티 menu alone, for a 콘티 received as a PDF.
            if canImportConti(service) {
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        if readingImport { ProgressView().controlSize(.small) }
                        contiMenu(service, contis: contis, built: built, pieces: pieces)
                    }
                    Text(readingImport ? "받은 콘티를 읽는 중…" : "다른 곳에서 받은 콘티 PDF가 있으면 「콘티」에서 순서를 만들거나, 카톡·메일에서 SolaPraise로 공유하세요.")
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                // After the service, the songs outlive the 콘티 — next
                // week's overwrites this one: kept in the archive playlist
                // and on each song's 지난 예배, offered once the service is
                // over, where "what we sang" is a fact rather than a plan.
                // Rechecked each minute: the badges come when the service
                // ends, not on the next redraw after it. On one line when
                // the four fit (iPad); else 기록 · 보관 above, rather than
                // four badges squeezed until their words wrap (iPhone).
                TimelineView(.everyMinute) { _ in
                    let after = hasHappened(service)
                    let set = HStack(spacing: 10) {
                        listenButton(service)
                        contiMenu(service, contis: contis, built: built, pieces: pieces)
                        standButton(service, stand: stand)
                    }
                    let kept = HStack(spacing: 10) {
                        recordBadge(service)
                        archiveBadge(service)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            Spacer(minLength: 0)
                            if after { kept }
                            set
                        }
                        VStack(alignment: .trailing, spacing: 8) {
                            if after { kept }
                            set
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }

                if let note = archiveStore.note, hasHappened(service) {
                    Text(note).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                if !hasHappened(service) {
                    contiStatus(service)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Group {
                    if preparingStand {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("콘티 파일을 곡별로 나누는 중…")
                        }
                    } else {
                        // Charts borrowed from an earlier service count: they
                        // are what 전체 악보 and the 콘티 will use.
                        let borrowed = stand.filter { $0.earlierDay != nil }.count
                        Text(contis.isEmpty && pieces.isEmpty && borrowed == 0
                             ? "콘티 폴더에 날짜로 시작하는 콘티 PDF를 두거나, 곡마다 「악보 추가」로 찾거나 올리세요."
                             : [contis.first.map { "콘티 \(($0.name as NSString).deletingPathExtension)" },
                                pieces.isEmpty ? nil : "곡별 악보 \(pieces.count)개",
                                borrowed == 0 ? nil : "지난 예배 악보 \(borrowed)곡"]
                                .compactMap { $0 }.joined(separator: " · ")
                                + (team.latestManifest(for: service).map { " — 전체 악보는 올린 콘티 v\($0.version)의 키로 엽니다." }
                                   ?? " — 전체 악보는 순서의 키로 엽니다."))
                            .multilineTextAlignment(.trailing)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// 기록 — each song's key and notes onto its 지난 예배 on the 곡 메모
    /// tab — offered once the service is over, after a preview.
    @ViewBuilder
    private func recordBadge(_ service: TeamService) -> some View {
        if !team.sung(in: service).isEmpty, sheetId != nil {
            let recorded = team.isRecorded(service)
            Button { recording = service } label: {
                ChartBadge(text: recorded ? "기록됨" : "기록",
                           systemImage: recorded ? "checkmark.circle.fill" : "square.and.pencil",
                           tint: recorded ? .green : .accentColor, large: true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(recorded ? Color.green : Color.accentColor)
            .accessibilityLabel(recorded ? "곡 메모에 기록됨" : "곡 메모에 예배 기록")
        }
    }

    /// 보관 — into CCC_예배찬양곡_모음 — drawn as the badges beside it. Once
    /// filed it stops being a button: again could only add duplicates.
    @ViewBuilder
    private func archiveBadge(_ service: TeamService) -> some View {
        let songs = team.plan(for: service).filter { $0.kind == .song && $0.videoId != nil }
        if !songs.isEmpty {
            let archived = archiveStore.hasArchived(service)
            Button {
                // The list is in a YouTube account: asked for when pressed,
                // not a button that silently does nothing.
                guard TeamYouTube.canWrite(auth: auth, church: churchYouTube) else {
                    AccountPrompter.shared.ask("예배 찬양을 YouTube 재생목록에 보관하려면", for: .youtube)
                    return
                }
                Task { await archive(service, songs: songs) }
            } label: {
                HStack(spacing: 4) {
                    if archiveStore.isWorking { ProgressView().controlSize(.small) }
                    ChartBadge(text: archived ? "보관됨" : "보관",
                               systemImage: archived ? "checkmark.circle.fill" : "tray.and.arrow.down",
                               tint: archived ? .green : .accentColor, large: true)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(archived ? Color.green : Color.accentColor)
            .disabled(archived || archiveStore.isWorking)
            .accessibilityLabel(archived ? "CCC_예배찬양곡_모음에 보관됨" : "CCC_예배찬양곡_모음에 보관")
        }
    }

    /// 이어 듣기: the service's songs, first to last, as one queue — the
    /// set as a playlist of this app's own, each song from where its link
    /// begins (PlanItem.playable). Not a YouTube playlist: nothing is
    /// made or written anywhere.
    ///
    /// WHY A BUTTON: a song's own ▶ already played the set from that song
    /// on, and for that this was left out — but nothing on the screen said
    /// so, and the whole set looked like something the 예배 tab could not
    /// play (user, 2026-11-28).
    @ViewBuilder
    private func listenButton(_ service: TeamService) -> some View {
        let songs = team.plan(for: service).filter { $0.kind == .song }.compactMap(\.playable)
        if !songs.isEmpty {
            Button {
                host.play(queue: songs, startIndex: 0, purpose: .worship, curated: true)
            } label: {
                ChartBadge(text: "이어 듣기", systemImage: "play.fill", large: true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("이 예배 찬양 \(songs.count)곡 이어 듣기")
        }
    }

    private func standButton(_ service: TeamService, stand: [ScoreStandItem]) -> some View {
        Button {
            Task {
                preparingStand = true
                await placeContiPages(service, waitingAtMost: 4)
                preparingStand = false
                openStand(service, performing: true)
            }
        } label: {
            ChartBadge(text: "전체 악보", systemImage: "music.note.list", large: true)
        }
        .buttonStyle(.plain)
        .foregroundStyle(stand.isEmpty ? Color.secondary : Color.accentColor)
        .disabled(stand.isEmpty || preparingStand)
    }

    /// The service's 콘티, around what the team does with it: make the next
    /// version — put up for every member's 전체 악보 and its PDF into the
    /// 콘티 folder, always both — or open one already made; share it; open
    /// the folder. The rest — a PDF made elsewhere, its pages on the songs,
    /// the 원래 키 묶음 — under 「그 밖에」.
    private func contiMenu(_ service: TeamService, contis: [Attachment], built: Attachment?,
                           pieces: [Attachment]) -> some View {
        let versions = contiVersions(service)
        let latest = team.latestManifest(for: service)
        let moved = latest == nil || !changesSincePublished(service).isEmpty
        let next = team.nextContiVersion(for: service)
        let latestWithoutFile = latest.flatMap { manifest in
            versions.first { $0.version == manifest.version && $0.files.isEmpty }
        }
        let shared = versions.first { !$0.files.isEmpty }
        return Menu {
            Section {
                // A 콘티 someone else made, sent as one PDF: read, and its
                // songs set against the 순서 (ContiImportSheet).
                //
                // NAMED FOR BOTH CASES. It was 「받은 콘티 PDF로 순서
                // 만들기」, and a leader whose 순서 was already made, with
                // the charts arriving as a PDF, could not tell this was the
                // way for that too — nor how it differed from the upload
                // under 「그 밖에」 (user, 2026-11-28). The second line says
                // what it will do to the 순서 as it stands.
                if canImportConti(service) {
                    let begun = team.plan(for: service).contains { $0.kind == .song }
                    Button { importPicking = service } label: {
                        Label("받은 콘티 PDF 불러오기", systemImage: "doc.viewfinder")
                        Text(begun ? "순서의 곡에 악보를 곡마다 나눠 붙이기" : "곡을 읽어 순서 만들고 악보 붙이기")
                    }
                    .disabled(readingImport)
                }
                if moved {
                    Button {
                        publishing = service
                    } label: {
                        // Disabled, it says why rather than just greying.
                        Label(isPreparer(service) ? "새 콘티 v\(next) 만들기"
                              : "새 콘티 v\(next) — 준비한 사람·리더만",
                              systemImage: "doc.badge.plus")
                    }
                    .disabled(standItems(service).isEmpty || publishBusy || !canPublish || !isPreparer(service))
                } else if let latestWithoutFile {
                    // Put up before every version had its file.
                    Button {
                        exportPublished(service, version: latestWithoutFile.version)
                    } label: {
                        Label("콘티 v\(latestWithoutFile.version) PDF 콘티 폴더에 올리기", systemImage: "doc.badge.arrow.up")
                    }
                    .disabled(publishBusy || !canPublish)
                } else if let latest {
                    Button {} label: {
                        Label("새 콘티 — v\(latest.version) 이후 바뀐 것 없음", systemImage: "doc.badge.plus")
                    }
                    .disabled(true)
                }
                // Beside it, not only under 버전: nothing changed is when a
                // 콘티 is taken down to be made again, and the way was two
                // menus deep where nobody looked (user, 2026-11-14).
                if let latest, canPublish, isPreparer(service),
                   let version = versions.first(where: { $0.version == latest.version && $0.manifest != nil }) {
                    Button(role: .destructive) { takingDown = (version, service) } label: {
                        Label("콘티 v\(latest.version) 내리기", systemImage: "arrow.uturn.down")
                    }
                }
                if let shared, let file = shared.files.first {
                    Button { shareConti(service, file, version: shared.version) } label: {
                        Label("콘티 공유 — v\(shared.version)", systemImage: "square.and.arrow.up")
                    }
                }
                if let folder = ContiFolder.folderURL {
                    Button { openURL(folder) } label: { Label("콘티 폴더 열기", systemImage: "folder") }
                }
            }
            if !versions.isEmpty {
                Section("버전 — 최신부터") {
                    ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                        contiVersionMenu(service, version, latest: index == 0)
                    }
                }
            }
            Section {
                Menu {
                    // The file alone, unread: nothing goes into the 순서
                    // and no page goes to a song until 「곡별 페이지 지정」.
                    // For a file 「불러오기」 cannot read — photos — or
                    // whose reading went wrong.
                    AttachmentMenu(service: service, song: "", sheetId: sheetId) {
                        Label("읽지 않고 파일만 올리기 (사진·PDF)", systemImage: "square.and.arrow.up")
                    }
                    if let file = team.chartContis(for: service).first {
                        Button { assigningConti = (file, service) } label: {
                            Label("곡별 페이지 지정 — \((file.name as NSString).deletingPathExtension)",
                                  systemImage: "rectangle.split.3x1")
                        }
                    }
                    if let built {
                        Button { openURL(built.url) } label: { Label("원래 키 묶음 PDF 열기 (참고용)", systemImage: "doc") }
                    }
                    Button {
                        Task { await buildServicePDF(service) }
                    } label: {
                        Label(built == nil ? "원래 키 묶음 PDF 만들기 (참고용)" : "원래 키 묶음 PDF 다시 만들기 (참고용)",
                              systemImage: "doc.badge.plus")
                    }
                    .disabled(pieces.isEmpty || buildingPDF)
                } label: {
                    Label("그 밖에", systemImage: "ellipsis.circle")
                }
            }
        } label: {
            HStack(spacing: 4) {
                if buildingPDF || publishBusy { ProgressView().controlSize(.small) }
                ChartBadge(text: "콘티", systemImage: "doc.badge.plus", large: true)
            }
        }
        .menuOrder(.fixed)
        .foregroundStyle(Color.accentColor)
    }

    /// One version in the 콘티 menu: open it on the stand (a version put up)
    /// or its PDF; make the PDF it is missing; share; take its file off.
    @ViewBuilder
    private func contiVersionMenu(_ service: TeamService, _ version: ContiVersion, latest: Bool) -> some View {
        let day = (version.manifest?.at ?? version.files.first?.addedAt)
            .map { " · " + $0.formatted(.dateTime.month(.defaultDigits).day()) } ?? ""
        let by = version.manifest.map { $0.by.isEmpty ? "" : " " + $0.by } ?? ""
        Menu {
            if version.manifest != nil {
                Button { openStand(service, published: true, version: version.version, performing: true) } label: {
                    Label("전체 악보로 열기", systemImage: "music.note.list")
                }
            }
            ForEach(version.files, id: \.fileId) { file in
                Button { openURL(file.url) } label: {
                    Label(version.files.count > 1 ? "PDF 열기 — \((file.name as NSString).deletingPathExtension)" : "PDF 열기",
                          systemImage: "doc.richtext")
                }
            }
            if version.manifest != nil, version.files.isEmpty {
                Button { exportPublished(service, version: version.version) } label: {
                    Label("PDF 만들어 콘티 폴더에 올리기", systemImage: "doc.badge.arrow.up")
                }
                .disabled(publishBusy || !canPublish)
            }
            if let file = version.files.first {
                Button { shareConti(service, file, version: version.version) } label: {
                    Label("공유", systemImage: "square.and.arrow.up")
                }
            }
            // The whole version back: off every member's 전체 악보 and out
            // of the folder — for a 콘티 to be made again unchanged.
            // The team's 콘티: whoever prepares it, or a leader (isPreparer).
            if version.manifest != nil, canPublish, isPreparer(service) {
                Button(role: .destructive) { takingDown = (version, service) } label: {
                    Label("콘티 v\(version.version) 내리기", systemImage: "arrow.uturn.down")
                }
            }
            if !team.isReadOnly, version.manifest == nil {
                ForEach(version.files, id: \.fileId) { file in
                    Button(role: .destructive) { removingConti = (file, service) } label: {
                        Label(version.files.count > 1 ? "지우기 — \((file.name as NSString).deletingPathExtension)" : "PDF 지우기",
                              systemImage: "trash")
                    }
                }
            }
        } label: {
            Label("v\(version.version)" + day + by + (latest ? " · 최신" : ""),
                  systemImage: version.files.isEmpty ? "music.note.list" : latest ? "doc.richtext.fill" : "doc.richtext")
        }
    }

    /// One version of a service's 콘티: put up in the app, a file — in the
    /// 콘티 folder, or one the app made where the account could not write
    /// there — or both, by one numbering (ContiManifest.nextVersion).
    struct ContiVersion: Identifiable {
        let version: Int
        var manifest: ContiManifest? = nil
        var files: [Attachment] = []
        var id: Int { version }
    }

    /// Every version, newest first.
    private func contiVersions(_ service: TeamService) -> [ContiVersion] {
        var byVersion: [Int: ContiVersion] = [:]
        for manifest in team.manifests(for: service) {
            byVersion[manifest.version] = ContiVersion(version: manifest.version, manifest: manifest)
        }
        let folder = team.contis(for: service)
        let madeHere = team.attachments(for: service).filter { file in
            (team.contiRecords.built[file.fileId] ?? 0) > 0 && !folder.contains { $0.fileId == file.fileId }
        }
        for file in folder + madeHere {
            let built = team.contiRecords.built[file.fileId] ?? 0
            let version = built > 0 ? built : ContiFolder.version(in: file.name)
            byVersion[version, default: ContiVersion(version: version)].files.append(file)
        }
        return byVersion.values.sorted { $0.version > $1.version }
    }

    /// A version to the team's chat: its name and its file's link — the
    /// folder is readable by link, so it opens without the app.
    private func shareConti(_ service: TeamService, _ file: Attachment, version: Int) {
        let day = service.date.formatted(.dateTime.month(.defaultDigits).day())
        SharePresenter.present(items: ["\(day) \(service.title) 콘티 v\(version)\n\(file.url.absoluteString)"])
    }

    /// The service's song charts in 순서 order, each with the key the 순서
    /// gives that song.
    /// Every version of each song's chart, newest first: its pages in each
    /// of the latest 콘티 versions and each chart attached to it.
    ///
    /// The team works both ways. A 콘티 may come first and everything is
    /// read from it; or each song's charts are shared first — compared,
    /// transposed — and the 콘티 is put together from them, its versions
    /// rising as the team agrees how to sing it. So no source wins by kind:
    /// the newest does, whether a 콘티 or a song's chart attached after it.
    private func songVersions(_ service: TeamService) -> [String: [ScoreStandItem]] {
        let plan = team.plan(for: service)
        let attachments = team.attachments(for: service)
        let contis = Array(team.chartContis(for: service).prefix(3))
        let day = DateFormatter()
        day.dateFormat = "M/d"
        var out: [String: [ScoreStandItem]] = [:]
        for song in plan where song.kind == .song {
            var sources: [(item: ScoreStandItem, at: Date?, rank: Int)] = []
            for (rank, conti) in contis.enumerated() {
                let pages = ContiPages.pages(of: conti.fileId, for: song.title)
                guard !pages.isEmpty else { continue }
                let stem = (conti.name as NSString).deletingPathExtension
                let pageText = pages.count == 1 ? "\(pages[0] + 1)쪽" : "\(pages[0] + 1)–\(pages[pages.count - 1] + 1)쪽"
                sources.append((ScoreStandItem(attachment: conti, song: song.title, teamKey: song.key, pages: pages,
                                               versionLabel: "콘티 \(stem) · \(pageText)"),
                                conti.addedAt, rank))
            }
            for (offset, chart) in attachments.enumerated() where !chart.belongsToService && PlanSongTitle.sameSong(chart.song, song.title) {
                let when = chart.addedAt.map { " · \(day.string(from: $0)) 올림" } ?? ""
                let who = uploader(chart).map { " · \($0)" } ?? ""
                sources.append((ScoreStandItem(attachment: chart, song: song.title, teamKey: song.key,
                                               versionLabel: "악보 \(chart.name)\(when)\(who)"),
                                chart.addedAt, 100 - offset))
            }
            // Newest first; without a time, the 콘티's own version order,
            // then the sheet's (later rows were added later).
            sources.sort { a, b in
                switch (a.at, b.at) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.rank < b.rank
                }
            }
            // Nothing for it on this service: the charts it was last played
            // from, on an earlier one — a song coming round again should not
            // look as if the team had never had a chart for it.
            if sources.isEmpty {
                for chart in team.earlierCharts(videoId: song.videoId, title: song.title, before: service.date) {
                    sources.append((ScoreStandItem(attachment: chart, song: song.title, teamKey: song.key,
                                                   versionLabel: "악보 \(chart.name)", earlierDay: chart.date),
                                    chart.addedAt, 0))
                }
            }
            if !sources.isEmpty { out[song.title] = sources.map(\.item) }
        }
        return out
    }

    // MARK: - Assignments

    /// Services coming where the leader has put this member on a part, not
    /// yet seen on this device. Schedule is where a leader assigns, and
    /// nothing told the member — they found out on Sunday, or by asking.
    private var newAssignments: [(service: TeamService, parts: [String], key: String)] {
        guard let me = team.rosterName(for: team.actingEmail(auth: auth, planning: planning) ?? "") else { return [] }
        let seen = Set(seenAssignmentsRaw.split(separator: "\n").map(String.init))
        return team.assignments(of: me).filter { !seen.contains($0.key) }
    }

    @ViewBuilder
    private var assignmentBanner: some View {
        let fresh = newAssignments
        if !fresh.isEmpty {
            Section {
                ForEach(fresh, id: \.key) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: "music.mic")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(RosterMessage.day(entry.service.date) + " " + entry.service.title)
                                .font(.subheadline.weight(.semibold))
                            Text(RosterMessage.withRo(entry.parts.joined(separator: ", ")) + " 배정되었습니다")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button("확인") {
                            seenAssignmentsRaw += (seenAssignmentsRaw.isEmpty ? "" : "\n") + entry.key
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { scrollTo?(Calendar.current.startOfDay(for: entry.service.date)) }
                }
            }
            .listRowBackground(Color.accentColor.opacity(0.12))
            // Seen here: no notification for it later.
            .onAppear {
                #if DEBUG
                if DebugHarness.notifyCheck { return }
                #endif
                TeamNotifications.markNotified(fresh.map(\.key))
            }
        }
    }

    /// 배정표 보내기 is taken down for now (user, 2026-10-31: hardly used;
    /// the team sends 순서 요약 보내기 instead). The code stays (and
    /// RosterMessage with it); this one switch brings it back. Both devices.
    static let sendsRoster = false

    /// 배정표 보내기's message for a service: the parts as the row's chips
    /// show them — who answered for a part and whom the leader put on one —
    /// an empty 인도 or keys first, and the service's own time.
    private func rosterText(_ service: TeamService) -> String {
        let staffed = holders(service, team.responses(for: service))
        var order: [String] = [], people: [String: [String]] = [:]
        for holder in staffed.holders {
            if people[holder.role] == nil { order.append(holder.role) }
            people[holder.role, default: []].append(holder.who)
        }
        let parts = staffed.missing.map { (part: $0, who: "") }
            + order.map { (part: $0, who: people[$0]!.joined(separator: ", ")) }
        return RosterMessage.text(day: service.date, title: service.title,
                                  time: service.time ?? Self.clockFormatter.string(from: serviceStart(service)),
                                  parts: parts, pending: team.pendingNames(for: service), link: teamSheetURL)
    }

    /// 순서 요약 보내기's paragraph: the songs as sung, the 헌금·헌신 찬양
    /// (the church sheet's 헌신찬양 when no song is marked), and the
    /// rehearsal before it that week — its time and whoever leads its
    /// 시편 or 기도.
    private func summaryText(_ service: TeamService) -> String {
        // The key a song is played in once a 콘티 is put up — what every
        // stand opens in — not the 순서's, which can say G over a stand in A.
        let published = team.latestManifest(for: service)?.songs ?? []
        let songs = team.plan(for: service).filter { $0.kind == .song }.map { song in
            let key = published.first { PlanSongTitle.sameSong($0.title, song.title) }?.key ?? song.key
            return ContiSummary.Song(title: PlanSongTitle.split(song.title).title, key: key,
                                     role: SongRole.of(notes: song.notes, orderLabel: song.orderLabel))
        }
        let calendar = Calendar.current
        let weekBefore = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: service.date)) ?? service.date
        let rehearsal = team.services
            .filter { $0.isRehearsal && $0.date >= weekBefore && $0.start() <= service.start() }
            .max { $0.start() < $1.start() }
            .map { practice in
                ContiSummary.Rehearsal(
                    date: practice.date,
                    time: Self.clock(of: practice.time),
                    leads: holders(practice, team.responses(for: practice)).holders
                        .filter { ContiSummary.isDevotion($0.role) }
                        .map { (part: $0.role, who: $0.who) })
            }
        // The service's own playlist if it has one, else the team's — where
        // 재생목록으로 내보내기 puts the 콘티.
        let playlist: ContiSummary.Playlist? = {
            if let own = service.playlistId, !own.isEmpty, let url = YouTubeID.playlistURL(own) {
                return .init(title: nil, url: url)
            }
            let id = TeamPlaylist.id
            guard !id.isEmpty, let url = YouTubeID.playlistURL(id) else { return nil }
            return .init(title: TeamPlaylist.title, url: url)
        }()
        return ContiSummary.text(day: service.date, service: service.title, songs: songs,
                                 dedication: team.churchNote(for: service)?.dedicationSong,
                                 rehearsal: rehearsal, playlist: playlist)
    }

    /// Hour and minute of a time as the sheet writes it — 「9:30 AM」 or
    /// 「오전 9:30」; nil for anything else, never a guess.
    private static func clock(of time: String?) -> DateComponents? {
        guard let time = time?.trimmingCharacters(in: .whitespaces), !time.isEmpty else { return nil }
        let korean = DateFormatter()
        korean.locale = Locale(identifier: "ko_KR")
        korean.dateFormat = "a h:mm"
        guard let parsed = TeamSheet.timeFormatter.date(from: time) ?? korean.date(from: time) else { return nil }
        return Calendar.current.dateComponents([.hour, .minute], from: parsed)
    }

    /// What each song's chart carries besides, by song as written: as the
    /// 헌금송, who prays and the call before the offering; the team's
    /// 곡 메모; and the 진행 planned for it, last, on a line of its own
    /// (「진행: V1 C V2 C B C」 — the stand draws it as the parts). The
    /// first line heads the card.
    private func offeringNotices(_ service: TeamService) -> [String: String] {
        var out: [String: String] = [:]
        for item in team.plan(for: service) where item.kind == .song {
            var lines: [String] = []
            if item.offering.isOffering {
                lines += ["헌금 찬양" + (item.offering.prayer.map { " · 헌금기도: \($0)" } ?? ""), OfferingNote.call]
            }
            if let memo = team.memo(for: item.title) {
                lines += lines.isEmpty ? ["팀 메모", memo.text] : ["메모: " + memo.text]
            }
            if let form = item.form { lines.append("\(SongForm.label): \(form.text)") }
            if !lines.isEmpty { out[item.title] = lines.joined(separator: "\n") }
        }
        return out
    }

    /// A song's chart taken off it from the stand — its attachment row, and
    /// its file when this account put it up.
    private func removeVersion(_ version: ScoreStandItem) async -> String? {
        guard let sheetId else { return "시트가 연결되어 있지 않습니다." }
        return await team.removeAttachment(version.attachment, sheetId: sheetId)
    }

    /// Each song's corner line on a 콘티 made here, by song as written:
    /// 「2026/10/18 주일2부 - 1. 곡」 — numbered among the songs, as sung.
    /// A 콘티 put up, numbered as it was put up.
    private func contiCaptions(_ service: TeamService, manifest: ContiManifest) -> [String: String] {
        var out: [String: String] = [:]
        for (index, song) in manifest.songs.enumerated() where out[song.title] == nil {
            out[song.title] = ContiCaption.text(date: service.date, service: service.title,
                                                order: index + 1, song: PlanSongTitle.split(song.title).title)
        }
        return out
    }

    private func contiCaptions(_ service: TeamService) -> [String: String] {
        let songs = team.plan(for: service).filter { $0.kind == .song }
        var out: [String: String] = [:]
        for (index, song) in songs.enumerated() where out[song.title] == nil {
            out[song.title] = ContiCaption.text(date: service.date, service: service.title,
                                                order: index + 1, song: PlanSongTitle.split(song.title).title)
        }
        return out
    }

    /// The stand's set: each song's newest version, then the rest.
    private func standItems(_ service: TeamService) -> [ScoreStandItem] {
        let plan = team.plan(for: service)
        let versions = songVersions(service)
        // Each song in the version chosen for the 콘티, else its newest.
        let scope = ContiChoice.scope(service)
        var items = plan.filter { $0.kind == .song }.compactMap { song in
            versions[song.title].flatMap { pick($0, scope: scope, song: song.title) }
        }
        // Only songs of the 순서. A chart stays on the Attachments tab when
        // its song is taken out of the 순서, and it was added after the set
        // here — so a song taken out was still in 전체 악보, and in the 콘티
        // made from it (user, 2026-10-31).
        // What of the newest 콘티 is no song of the 순서, or all of it when
        // its pages could not be placed.
        if let latest = team.chartContis(for: service).first {
            let name = (latest.name as NSString).deletingPathExtension
            if let placed = ContiPages.cached(latest.fileId), !placed.isEmpty {
                let count = ContiPages.pageCount(latest.fileId) ?? ((placed.keys.max() ?? 0) + 1)
                let rest = (0..<count).filter { placed[$0] == nil }
                if !rest.isEmpty {
                    items.append(ScoreStandItem(attachment: latest, song: "\(name) · 나머지", teamKey: nil, pages: rest))
                }
            } else if items.isEmpty {
                items.append(ScoreStandItem(attachment: latest, song: name, teamKey: nil))
            }
        }
        return items
    }


    /// The set in 순서 order with a title page for each song that has no
    /// chart yet; charts that are no song of the 순서 stay after it.
    private func withTitlePages(_ items: [ScoreStandItem], _ service: TeamService) -> [ScoreStandItem] {
        let songs = team.plan(for: service).filter { $0.kind == .song }
        var rest = items
        var out: [ScoreStandItem] = []
        for song in songs {
            if let at = rest.firstIndex(where: { PlanSongTitle.sameSong($0.song, song.title) }) {
                out.append(rest.remove(at: at))
            } else if let again = out.first(where: { !$0.isBlank && PlanSongTitle.sameSong($0.song, song.title) }) {
                out.append(again)   // sung twice: its chart again, as before
            } else {
                out.append(.blank(song: song.title, key: song.key, videoId: song.videoId, date: service.date))
            }
        }
        return out + rest
    }

    // MARK: - 콘티 put up (ContiManifest)

    /// Opens 전체 악보: on the latest 콘티 put up, when there is one — what
    /// the team plays from — in its keys, for everyone; the person
    /// preparing the next one goes to it with the stand's 「준비 중」 chip
    /// (user, 2026-11-20: 예배 opens the last 콘티 made, in its keys).
    private func openStand(_ service: TeamService, startSong: String? = nil, published: Bool? = nil,
                           version: Int? = nil, exportOnOpen: Bool = false, performing: Bool = false) {
        let manifest = shownManifest(service, version: version)
        let usePublished = manifest != nil && (published ?? true)
        if usePublished, let manifest {
            // The latest is adopted — its keys, 원본, readings. An older one
            // looked at is not: adopting it reset the keys being worked on
            // now, and again on going back. A PDF of an older one is made
            // as it was, so that one is adopted.
            // The latest is opened in its own keys every time: a key
            // stepped here to practise is not kept for 예배 (user,
            // 2026-11-20). The room's 세션 리더 brings stands back to them
            // too (ScoreStandModel.startLeading).
            let latest = team.latestManifest(for: service)
            if manifest.version == latest?.version || exportOnOpen {
                ScoreStandModel.adopt(manifest, items: publishedSet(service, manifest).items,
                                      resetKeys: manifest.version == latest?.version)
            }
            if manifest.version == latest?.version { ContiManifest.markSeen(manifest) }
        }
        markChartsSeen(service)
        standOpen = StandOpen(service: service, startSong: startSong, published: usePublished,
                              version: usePublished ? version : nil, exportOnOpen: exportOnOpen && usePublished,
                              performing: performing && !exportOnOpen)
    }

    /// A version put up, by its number; nil, the latest.
    private func shownManifest(_ service: TeamService, version: Int?) -> ContiManifest? {
        guard let version else { return team.latestManifest(for: service) }
        return team.manifests(for: service).first { $0.version == version }
    }

    /// The 콘티 put up that 예배 opens on: the latest (openStand).
    private func playedManifest(_ service: TeamService) -> ContiManifest? {
        team.latestManifest(for: service)
    }

    /// The services read ahead: those of the coming week.
    private var comingServices: [TeamService] {
        let today = Calendar.current.startOfDay(for: Date())
        let week = Calendar.current.date(byAdding: .day, value: 8, to: today) ?? today
        return team.services.filter { !$0.isPast && !$0.isRehearsal && $0.date < week }
            .sorted { $0.date < $1.date }
    }

    /// What starts reading ahead again: a service, a 콘티 version or a
    /// chart coming in.
    private var aheadKey: String {
        comingServices.map { service in
            let day = Calendar.current.startOfDay(for: service.date)
            return "\(service.id):\(team.latestManifest(for: service)?.version ?? 0):\(team.attachments[day]?.count ?? 0)"
        }.joined(separator: "|")
    }

    /// Each coming service's charts — of the 콘티 put up first, then the
    /// one being prepared — read once, in the background (readAhead).
    private func readAheadComing() async {
        try? await Task.sleep(for: .seconds(2))
        for service in comingServices {
            if Task.isCancelled { return }
            let published = playedManifest(service).map { publishedSet(service, $0).items } ?? []
            await ScoreStandModel.readAhead(published + standItems(service))
        }
    }

    /// A song's 악보 from the 순서: as 전체 악보, on the 콘티 put up and in
    /// its key — every time, as 예배 opens it.
    private func openSongStand(_ service: TeamService, song: String) {
        if let manifest = playedManifest(service) {
            ScoreStandModel.adopt(manifest, items: publishedSet(service, manifest).items.filter {
                PlanSongTitle.sameSong($0.song, song)
            }, resetKeys: true)
        }
        standSong = SongStand(service: service, song: song)
    }

    /// Whether 곡 정보 can be changed here. The sample, in a debug build,
    /// as though signed in — unless -uiTestGuest asks for it signed out.
    private var canEditSongs: Bool {
        #if DEBUG
        if team.isSample { return !DebugHarness.args.contains("-uiTestGuest") }
        #endif
        return sheetId != nil && !team.isReadOnly && !team.isGuest
    }

    /// Put up by this person, on any of their devices.
    private func isMine(_ manifest: ContiManifest) -> Bool {
        let me = team.actingEmail(auth: auth, planning: planning)
        let name = me.flatMap { team.rosterName(for: $0) } ?? me ?? ""
        return !name.isEmpty && manifest.by == name
    }

    /// Whether this account can put a 콘티 up: write to the team sheet.
    private var canPublish: Bool {
        #if DEBUG
        if team.isSample { return true }
        #endif
        return sheetId != nil && !team.isReadOnly
    }

    /// The person preparing a service's 콘티: whoever put the last one up
    /// (on any of their devices), or a leader when the Members tab names
    /// them. Before anything is put up, everyone is — it is all in the
    /// making.
    /// Whoever may change this 콘티, before the service.
    private func canImportConti(_ service: TeamService) -> Bool {
        !team.isReadOnly && team.mayEditConti(service) && !hasHappened(service) && sheetId != nil
    }

    /// A picked 콘티 PDF read into songs, then shown (ContiImportSheet).
    private func readImport(_ url: URL, for service: TeamService) async {
        importNote = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { importNote = "파일을 열 수 없습니다."; return }
        await readImport(data, name: url.lastPathComponent, for: service)
    }

    /// A 콘티 PDF — picked here, or shared to the app (IncomingConti).
    private func readImport(_ data: Data, name: String, for service: TeamService) async {
        importNote = nil
        // The app's own 콘티 is never taken back as charts.
        if ContiPages.isBuilt(data: data) { importNote = "이 앱이 만든 콘티 PDF입니다. 받은 콘티가 아닙니다."; return }
        readingImport = true
        defer { readingImport = false }
        // The team's names for its songs, so a page's title is written the
        // way the team writes it — this service's 순서 first: a 콘티 that
        // comes while the 순서 is being made names its songs as they are
        // there (ContiImportReader.identify takes the first that fits).
        var titles = team.plan(for: service).filter { $0.kind == .song }.map(\.title)
        for list in team.plans.values { for item in list where item.kind == .song { titles.append(item.title) } }
        for list in team.songs.values { for song in list { titles.append(song.title) } }
        var seen = Set<String>()
        let known = titles.filter { seen.insert($0).inserted }
        guard let result = await ContiImportReader.read(data: data, teamTitles: known), !result.songs.isEmpty else {
            importNote = "PDF에서 곡을 읽지 못했습니다."
            return
        }
        importJob = ContiImportJob(service: service, data: data, name: name, result: result)
    }

    /// The services a shared 콘티 may go to: the coming ones whose 순서
    /// this account may change, nearest first.
    private var incomingTargets: [TeamService] {
        Array(team.services.filter { !$0.isRehearsal && canImportConti($0) }.prefix(4))
    }

    /// A PDF shared to the app: which service it is for, asked — or, with
    /// none this account may change, said.
    private func takeIncoming() {
        guard let file = incoming.pending else { return }
        if incomingTargets.isEmpty {
            incoming.pending = nil
            importNote = "받은 콘티로 순서를 만들 수 있는 예배가 없습니다. 콘티를 고칠 수 있는 계정으로 연결해 주세요."
            return
        }
        incomingFile = file
        incoming.pending = nil
    }

    /// 「확인 중」 after the title: a song from a 콘티 someone else made.
    private func toConfirmMark(_ item: PlanItem) -> Text {
        guard item.kind == .song, ToConfirm.isMarked(item.notes) else { return Text("") }
        return Text("   확인 중").font(.caption.weight(.semibold)).foregroundStyle(.orange)
    }

    /// Every 확인 중 song confirmed: the mark taken off each, one by one.
    private func confirmAll(_ items: [PlanItem], in service: TeamService) async {
        guard let sheetId else { return }
        confirming = true
        defer { confirming = false }
        for item in items {
            if let failure = await team.editPlanSong(item, in: service, title: item.title, key: item.key,
                                                     confirming: true, sheetId: sheetId) {
                importNote = failure
                return
            }
        }
    }

    private func isPreparer(_ service: TeamService) -> Bool {
        // Only someone playing in it prepares it at all — before v1 it was
        // anyone with the sheet (audit 2026-11-20).
        guard team.mayEditConti(service) else { return false }
        guard let manifest = team.latestManifest(for: service) else { return true }
        let me = team.actingEmail(auth: auth, planning: planning)
        let name = me.flatMap { team.rosterName(for: $0) } ?? me ?? ""
        // A leader on the Members tab too: with no Leader column on the
        // Schedule tab, only v1's author could make v2.
        return (!name.isEmpty && manifest.by == name) || (team.hasLeaderColumn && canAssign)
            || me.map(team.isLeader(email:)) == true
    }

    /// The 콘티's songs as they now stand: each one's chart as chosen, and
    /// — for the person preparing it — the key it is played in here.
    private func workingSongs(_ service: TeamService, keys: Bool) -> [ContiManifest.Working] {
        let versions = songVersions(service)
        let scope = ContiChoice.scope(service)
        return team.plan(for: service).filter { $0.kind == .song }.map { song in
            let item = versions[song.title].flatMap { pick($0, scope: scope, song: song.title) }
            return .init(title: song.title,
                         key: keys ? (item.flatMap { ScoreStandModel.playedKey($0) } ?? song.key) : nil,
                         fileId: item?.attachment.fileId, pages: item?.pages,
                         original: keys ? item.map(ScoreStandModel.playsOriginal) ?? false : nil)
        }
    }

    /// What has changed since the last 콘티 put up. Keys only for the
    /// person preparing it: a member's own key on their stand is theirs.
    private func changesSincePublished(_ service: TeamService) -> [ContiManifest.Change] {
        guard let latest = team.latestManifest(for: service) else { return [] }
        let preparer = isPreparer(service)
        let before = latest.working.map { song in
            ContiManifest.Working(title: song.title, key: preparer ? song.key : nil, fileId: song.fileId, pages: song.pages,
                                  original: preparer ? song.original : nil)
        }
        return ContiManifest.changes(from: before, to: workingSongs(service, keys: preparer), same: PlanSongTitle.sameSong)
    }

    /// The stand's set from a 콘티 put up: each song's chart as it was
    /// chosen, in the key it was played in, first among its versions.
    private func publishedSet(_ service: TeamService, _ manifest: ContiManifest)
        -> (items: [ScoreStandItem], versions: [String: [ScoreStandItem]]) {
        var versions = songVersions(service)
        var items: [ScoreStandItem] = []
        for song in manifest.songs {
            let title = versions.keys.first { PlanSongTitle.sameSong($0, song.title) } ?? song.title
            var list = versions[title] ?? []
            let found = list.first { $0.attachment.fileId == song.fileId && $0.pages == song.pages }
            let attachment = found?.attachment ?? song.fileId.flatMap { team.attachment(fileId: $0) }
            guard let attachment else { continue }
            let item = ScoreStandItem(attachment: attachment, song: title, teamKey: song.key, pages: song.pages,
                                      versionLabel: "올린 v\(manifest.version)" + (found?.versionLabel.map { " · " + $0 } ?? ""),
                                      earlierDay: found?.earlierDay, videoId: found?.videoId)
            list.removeAll { $0.id == item.id }
            versions[title] = [item] + list
            items.append(item)
        }
        return (items, versions)
    }

    /// 전체 악보: the 콘티 put up, or the one being prepared (openStand).
    @ViewBuilder
    private func standCover(_ open: StandOpen) -> some View {
        let service = open.service
        // The 콘티 put up, or the one being prepared (openStand).
        let manifest = open.published ? shownManifest(service, version: open.version) : nil
        let set = manifest.map { publishedSet(service, $0) } ?? (items: standItems(service), versions: songVersions(service))
        let items = withTitlePages(set.items, service)
        ScoreStandView(items: items,
                       startAt: open.startSong.flatMap { song in
                           items.firstIndex { PlanSongTitle.sameSong($0.song, song) }
                       } ?? 0,
                       setTitle: service.date.formatted(.dateTime.month().day()) + " " + service.title,
                       versions: set.versions,
                       // A PDF is always of a 콘티 put up, named for it.
                       nextSetName: { manifest.map { contiName(service, version: $0.version) } ?? nextContiName(service) },
                       exportOnOpen: open.exportOnOpen,
                       // A 콘티 put up is exported as it was put up: its
                       // charts, its order — not picked again from now.
                       fixedSet: manifest != nil,
                       setCaptions: manifest.map { contiCaptions(service, manifest: $0) } ?? contiCaptions(service),
                       notices: offeringNotices(service),
                       songInfo: standSongInfo(service),
                       contiScope: ContiChoice.scope(service),
                       removeVersion: removeVersion,
                       shareChoice: sheetId == nil || team.isReadOnly ? nil : { item in
                           await team.chooseForConti(item, service: service, sheetId: sheetId!)
                       },
                       uploadSet: sheetId == nil || !team.canAttach ? nil : { data, name in
                           await team.uploadConti(data, name: name, service: service, sheetId: sheetId!,
                                                  by: team.actingEmail(auth: auth, planning: planning) ?? "")
                       },
                       setMode: setMode(open, manifest: team.latestManifest(for: service)),
                       refreshVersions: {
                           let now = songVersions(service)
                           return manifest.map { publishedSet(service, $0).versions } ?? now
                       },
                       isProposal: isProposal,
                       readsAhead: true,
                       startsPerforming: open.performing)
        // Its own stand for each opening: switched between the 콘티 put up
        // and the one being prepared, the cover stays up and would keep
        // the other set's songs and versions.
        .id(open.id)
    }

    /// One song's chart on the stand — its 악보 button.
    @ViewBuilder
    private func songCover(_ entry: SongStand) -> some View {
        let scope = ContiChoice.scope(entry.service)
        // On the 콘티 put up, when there is one: its chart, in its key.
        let published = playedManifest(entry.service).map { publishedSet(entry.service, $0) }
        let versions = published?.versions ?? songVersions(entry.service)
        let chosen = published?.items.first { PlanSongTitle.sameSong($0.song, entry.song) }
            ?? versions[entry.song].flatMap { pick($0, scope: scope, song: entry.song) }
        ScoreStandView(items: chosen.map { [$0] } ?? [],
                       setTitle: PlanSongTitle.split(entry.song).title,
                       versions: versions.filter { $0.key == entry.song },
                       notices: offeringNotices(entry.service),
                       songInfo: standSongInfo(entry.service),
                       contiScope: scope,
                       removeVersion: removeVersion,
                       shareChoice: sheetId == nil || team.isReadOnly ? nil : { item in
                           await team.chooseForConti(item, service: entry.service, sheetId: sheetId!)
                       },
                       refreshVersions: { songVersions(entry.service).filter { $0.key == entry.song } },
                       isProposal: isProposal,
                       readsAhead: true)
    }

    /// 「콘티 vN 올리기」, asked before it is done.
    private func publishAlert<Content: View>(_ content: Content) -> some View {
        content
        .sheet(item: $songInfo) { target in songInfoSheet(target) }
        .alert(publishing.map { "새 콘티 v\(team.nextContiVersion(for: $0)) 만들기" } ?? "",
               isPresented: Binding(get: { publishing != nil }, set: { if !$0 { publishing = nil } }),
               presenting: publishing) { service in
            // A version is made whole or not at all: put up for every
            // member's 전체 악보, and its PDF into the 콘티 folder — never a
            // version some see and the folder does not have.
            Button("만들기") {
                Task {
                    guard let manifest = await publish(service) else { return }
                    exportPublished(service, version: manifest.version)
                }
            }
            Button("취소", role: .cancel) {}
        } message: { service in
            Text(publishMessage(service))
        }
    }

    /// What 「올리기」 will put up, said before it does.
    private func publishMessage(_ service: TeamService) -> String {
        let songs = team.plan(for: service).filter { $0.kind == .song }
        let charted = songs.filter { songVersions(service)[$0.title]?.isEmpty == false }.count
        var lines = ["곡 \(songs.count)개" + (charted < songs.count ? " (악보 없는 곡 \(songs.count - charted)개)" : "")]
        if team.latestManifest(for: service) != nil {
            let since = changesSincePublished(service)
            lines.append(since.isEmpty ? "지난 버전과 같습니다."
                         : "바뀐 것: " + ContiManifest.summary(since) { PlanSongTitle.split($0).title })
        }
        lines.append("지금 보이는 키와 코드·가사 교정, 그림 그대로 PDF를 만들어 콘티 폴더에 올립니다. 「원본」으로 둔 곡은 인쇄된 그대로 들어갑니다. 멤버 앱의 전체 악보도 이 콘티로 열립니다.")
        return lines.joined(separator: "\n")
    }

    /// The stand's chip for the other 콘티: the one put up, or the one being
    /// prepared — offered only when the two differ.
    private func setMode(_ open: StandOpen, manifest: ContiManifest?) -> ScoreStandView.SetMode? {
        guard let manifest else { return nil }
        let service = open.service
        // An earlier version, opened from the list: back to the latest.
        if open.published, let version = open.version, version != manifest.version {
            return .init(label: "v\(version) · 지난 버전", other: "최신 v\(manifest.version)", switchTo: {
                openStand(service, published: true)
            })
        }
        let differs = !changesSincePublished(service).isEmpty
        if open.published {
            return .init(label: "올린 v\(manifest.version)", other: differs ? "준비 중" : "준비 중 (같음)", switchTo: {
                standOpen = StandOpen(service: service, published: false)
            })
        }
        return .init(label: differs ? "준비 중" : "준비 중 = v\(manifest.version)", other: "올린 v\(manifest.version)", switchTo: {
            openStand(service, published: true)
        })
    }

    /// Puts the 콘티 up: each song's chart as chosen, read here first when
    /// it has not been, with the key it is played in and its corrections.
    private func publish(_ service: TeamService) async -> ContiManifest? {
        publishBusy = true
        defer { publishBusy = false }
        // Before a chart is read: a view-only share learns it now, not
        // after every chart has been downloaded and read for nothing.
        if let refused = await team.mayPublishConti() {
            publishNote = refused.message
            return nil
        }
        await placeContiPages(service, waitingAtMost: 4)
        let versions = songVersions(service)
        let scope = ContiChoice.scope(service)
        var songs: [ContiManifest.Song] = []
        for song in team.plan(for: service) where song.kind == .song {
            if let item = versions[song.title].flatMap({ pick($0, scope: scope, song: song.title) }) {
                _ = await ScoreStandModel.readAndKeep(item)
                songs.append(ScoreStandModel.manifestSong(item, videoId: song.videoId))
            } else {
                songs.append(.init(title: song.title, videoId: song.videoId, key: song.key))
            }
        }
        let who = team.actingEmail(auth: auth, planning: planning) ?? ""
        switch await team.publishConti(songs: songs, service: service, by: who) {
        case .success(let manifest):
            ContiManifest.markSeen(manifest)
            publishNote = "콘티 v\(manifest.version)을 만들었습니다. 멤버 앱의 전체 악보가 이 콘티로 열립니다."
            return manifest
        case .failure(let error):
            publishNote = error.message
            return nil
        }
    }

    /// A PDF of a 콘티 put up — never of the one being prepared, so a
    /// file named v3 is what v3 is (ContiManifest) — made on the stand and
    /// put into the 콘티 folder.
    private func exportPublished(_ service: TeamService, version: Int? = nil) {
        openStand(service, published: true, version: version, exportOnOpen: true)
    }

    /// Charts put on the service's songs by someone else since this device
    /// last opened its 전체 악보 — a teammate's proposal. With no visit yet,
    /// the last three days'.
    private func newCharts(_ service: TeamService) -> [Attachment] {
        let seen = UserDefaults.standard.object(forKey: "conti.chartsSeen." + ContiChoice.scope(service)) as? Date
            ?? Date().addingTimeInterval(-3 * 86_400)
        let me = team.actingEmail(auth: auth, planning: planning)?.lowercased()
        return team.attachments(for: service).filter { chart in
            !chart.belongsToService && (chart.addedAt ?? .distantPast) > seen
                && chart.addedBy.lowercased() != me && !ContiPages.isBuilt(chart)
        }
    }

    private func markChartsSeen(_ service: TeamService) {
        UserDefaults.standard.set(Date(), forKey: "conti.chartsSeen." + ContiChoice.scope(service))
    }

    /// Who put a chart up, as the team calls them.
    private func uploader(_ chart: Attachment) -> String? {
        let email = chart.addedBy.trimmingCharacters(in: .whitespaces)
        guard !email.isEmpty else { return nil }
        if let name = team.rosterName(for: email) { return name }
        return email.contains("@") ? String(email.prefix { $0 != "@" }) : email
    }

    /// A chart a member proposed: put up by someone who is not a leader,
    /// where the Members tab names the leaders. It is one of the song's
    /// versions to compare, but does not become what everyone is shown
    /// until it is chosen (「콘티에 넣기」).
    private func isProposal(_ item: ScoreStandItem) -> Bool {
        guard team.hasLeaderColumn, item.earlierDay == nil, item.pages == nil else { return false }
        let email = item.attachment.addedBy.trimmingCharacters(in: .whitespaces)
        return !email.isEmpty && !team.isLeader(email: email)
    }

    private func pick(_ versions: [ScoreStandItem], scope: String, song: String) -> ScoreStandItem? {
        ContiChoice.pick(versions, scope: scope, song: song, isProposal: isProposal)
    }

    /// The 콘티's state in a line or two under its buttons: being prepared;
    /// put up; changed since; new to this member; and charts proposed.
    @ViewBuilder
    private func contiStatus(_ service: TeamService) -> some View {
        let manifests = team.manifests(for: service)
        let preparer = isPreparer(service)
        let fresh = newCharts(service)
        let short: (String) -> String = { PlanSongTitle.split($0).title }
        VStack(alignment: .trailing, spacing: 2) {
            if publishBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("콘티를 올리는 중 — 악보를 읽고 있습니다…")
                }
            } else if let latest = manifests.first {
                let since = changesSincePublished(service)
                let day = latest.at.formatted(.dateTime.month(.defaultDigits).day())
                // Not news to whoever put it up, on their other device either.
                if ContiManifest.isUnseen(latest), !isMine(latest) {
                    let what = manifests.dropFirst().first.map {
                        ContiManifest.summary(ContiManifest.changes(from: $0.working, to: latest.working,
                                                                    same: PlanSongTitle.sameSong), title: short)
                    } ?? "곡 \(latest.songs.count)개"
                    Label("콘티 v\(latest.version) 새로 올라옴" + (what.isEmpty ? "" : " · " + what), systemImage: "sparkles")
                        .foregroundStyle(Color.accentColor)
                } else if since.isEmpty {
                    Label("콘티 v\(latest.version) · \(day)" + (latest.by.isEmpty ? "" : " \(latest.by)"),
                          systemImage: "checkmark.seal")
                } else if preparer {
                    Label("v\(latest.version) 이후 바뀜 · " + ContiManifest.summary(since, title: short)
                          + " — 새 콘티 v\(team.nextContiVersion(for: service))는 콘티 메뉴에서",
                          systemImage: "pencil.circle")
                } else {
                    Label("콘티 v\(latest.version) · 수정 중", systemImage: "pencil.circle")
                }
                if preparer, contiVersions(service).first(where: { $0.version == latest.version })?.files.isEmpty == true {
                    Text("v\(latest.version)은 아직 콘티 폴더에 PDF가 없습니다 — 콘티 메뉴에서 올리세요")
                }
            } else {
                Label("준비 중 — 아직 올린 콘티가 없습니다", systemImage: "hammer")
            }
            if !fresh.isEmpty {
                let names = Array(Set(fresh.compactMap(uploader))).sorted().joined(separator: ", ")
                Label("새 악보 \(fresh.count)개" + (names.isEmpty ? "" : " · \(names)"), systemImage: "paperclip")
                    .foregroundStyle(Color.accentColor)
            }
            if let publishNote {
                Text(publishNote)
            }
        }
        .multilineTextAlignment(.trailing)
        // Wrapped, not cut: what changed is the point of the line.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The name of the 콘티 that would come next: the latest's name a
    /// version up — 「20261018 주일예배 찬양 v3」 — or, with none yet,
    /// 「YYYYMMDD <service> 찬양 v1」.
    private func nextContiName(_ service: TeamService) -> String {
        contiName(service, version: team.nextContiVersion(for: service))
    }

    /// A 콘티's name at a version: the latest file's name with that version
    /// — 「20261018 주일예배 찬양 v3」 — or, with no file yet, the day's.
    /// One numbering with the 콘티s put up in the app (ContiManifest).
    private func contiName(_ service: TeamService, version next: Int) -> String {
        let contis = team.contis(for: service)
        if let latest = contis.first {
            let stem = (latest.name as NSString).deletingPathExtension
                .replacingOccurrences(of: #"(?i)[\s_\-(]*v(?:er)?\.?\s*\d{1,2}\)?\s*$"#, with: "", options: .regularExpression)
            return "\(stem) v\(next)"
        }
        return "\(Self.contiDayFormatter.string(from: service.date)) \(service.title) 찬양 v\(next)"
    }

    /// Made once: the 콘티 menu asks for a name on every redraw.
    private static let contiDayFormatter: DateFormatter = {
        let day = DateFormatter()
        day.dateFormat = "yyyyMMdd"
        return day
    }()

    /// Works out, once per file, which page of the latest 콘티 versions is
    /// which song.
    private func placeContiPages(_ service: TeamService) async {
        let songs = team.plan(for: service).filter { $0.kind == .song }.map(\.title)
        for conti in team.chartContis(for: service).prefix(3) {
            await ContiPages.compute(for: conti, songs: songs)
        }
    }

    /// The same, waited for no longer than `seconds` before the stand opens:
    /// the first time, it downloads and reads each 콘티 — on a slow
    /// connection that held the stand behind a spinner for as long as the
    /// network took. It goes on after; a 콘티 split late is there the next
    /// time the stand opens.
    private func placeContiPages(_ service: TeamService, waitingAtMost seconds: Double) async {
        let work = Task { await placeContiPages(service) }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await work.value }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await group.next()
            group.cancelAll()
        }
    }

    private func buildServicePDF(_ service: TeamService) async {
        guard let sheetId else { return }
        buildingPDF = true
        pushNote = nil
        defer { buildingPDF = false }

        let plan = team.plan(for: service)
        let order = plan.enumerated().reduce(into: [String: Int]()) { out, pair in
            out[pair.element.title] = pair.offset
        }
        // Behind the 순서 they are played in, not the order they happened to
        // be uploaded — the document is for reading top to bottom.
        // Songs of the 순서 only: a song taken out leaves its chart on the
        // Attachments tab, and it is no part of this service any more.
        let planSongs = plan.filter { $0.kind == .song }.map(\.title)
        let pieces = team.attachments(for: service)
            .filter { chart in !chart.belongsToService && planSongs.contains { PlanSongTitle.sameSong($0, chart.song) } }
            .sorted { (order[$0.song] ?? .max) < (order[$1.song] ?? .max) }

        var sources: [ServicePDF.Source] = []
        for item in pieces {
            // URLSession, not Data(contentsOf:): that blocked the main
            // thread for every download in turn, freezing the screen for
            // as long as the slowest chart took.
            guard let (data, _) = try? await URLSession.shared.data(from: item.url.directDownload)
            else { continue }
            sources.append(.init(name: item.name, song: item.song, data: data))
        }
        guard !sources.isEmpty else {
            pushNote = "첨부 파일을 불러오지 못했습니다."
            return
        }

        guard let pdf = ServicePDF.build(
            service: service, plan: plan,
            note: team.churchNote(for: service), sources: sources
        ) else {
            pushNote = "PDF를 만들지 못했습니다."
            return
        }

        let day = TeamSheet.dateFormatter.string(from: service.date)
        let who = team.actingEmail(auth: auth, planning: planning) ?? ""

        // Replace rather than accumulate: a service has one current 콘티 PDF
        // and a list of five dated ones is a list nobody reads. Replaced
        // only once the new one is up — removing first lost the old PDF
        // whenever the upload then failed — and only the app's own, never a
        // 콘티 file a teammate uploaded.
        if let failure = await team.attach(
            data: pdf, name: "\(day)-콘티.pdf", mimeType: "application/pdf",
            song: "", to: service, sheetId: sheetId, by: who, replacingSameName: true
        ) {
            pushNote = failure
        }
    }

    private func removeItem(_ item: PlanItem, from service: TeamService) async {
        guard let sheetId else { return }
        pushNote = nil
        let failure = await team.removePlanItem(item, from: service, sheetId: sheetId)
        pushNote = failure
        Toast.shared.sheet(failure.map { "지우지 못했습니다 — \($0)" },
                           saved: "「\(PlanSongTitle.split(item.title).title)」 순서에서 뺌 — 시트에 저장됨")
    }

    // MARK: - Pushing the 콘티

    /// The review opens at once, saying it is reading; the playlist and the
    /// Songs tab are read together, not one after the other; the keys songs
    /// were last played in are looked up in one pass for all of them.
    ///
    /// WHY: choosing a playlist used to show nothing but a small spinner in
    /// the button for the length of two reads in a row, a search of every
    /// earlier service for every song, and a fixed wait for the picker to
    /// close — seconds, with nothing on screen to say anything was coming.
    private func push(_ playlistId: String, title: String, to service: TeamService) async {
        guard let sheetId else { return }
        pushNote = nil
        let review = PushReview(service: service, playlistTitle: title, songs: [], loading: true)
        reviewing = review

        let client = AppServices.client(auth: auth, quota: quota)
        async let itemsRead = try? client.playlistItems(playlistId: playlistId)
        async let rowsRead = try? team.rawSongRows(sheetId: sheetId)
        let items = await itemsRead
        let rows = await rowsRead
        // Closed meanwhile: nothing more to fill in.
        guard reviewing?.id == review.id else { return }
        guard let items else {
            reviewing = nil
            pushNote = "재생목록을 불러오지 못했습니다."
            return
        }

        let lastKey = team.lastKeys(before: service.date)
        let songs: [TeamSong] = items.enumerated().compactMap { index, item -> TeamSong? in
            guard !item.isUnavailable, let id = item.videoId else { return nil }
            // This video's chart, else one of the same song — a loose
            // substring match took 「은혜」's key for any title with it.
            let chart = sheets.first { $0.videoId == id }
                ?? sheets.first { PlanSongTitle.sameSong($0.title, item.title) }
            return TeamSong(
                order: index + 1,
                title: item.title,
                url: YouTubeID.watchURL(id),
                // The key the team last played it in; else a chart the app
                // made of it; else blank for the leader to fill.
                key: lastKey(id, item.title) ?? chart?.keyLabel,
                transpose: chart?.semitoneShift ?? 0,
                notes: nil,
                channel: item.channelTitle
            )
        }
        guard !songs.isEmpty else {
            reviewing = nil
            pushNote = "재생할 수 있는 곡이 없습니다."
            return
        }
        // What is already there, each with its row — to merge with, never
        // to overwrite unasked.
        var existing: [TeamSong] = []
        if let rows {
            let day = Calendar.current.startOfDay(for: service.date)
            existing = (TeamStore.parseSongs(rows)[day] ?? []).sorted { $0.order < $1.order }.map { song in
                var song = song
                if let row = song.row, rows.indices.contains(row - 1) { song.sheetRow = rows[row - 1] }
                return song
            }
        }
        #if DEBUG
        // The sample team has no sheet: its 순서's songs stand in.
        if existing.isEmpty, team.isSample {
            existing = team.plan(for: service).filter { $0.kind == .song }.enumerated().map { index, item in
                TeamSong(order: index + 1, title: item.title, url: item.url, key: item.key, transpose: 0, notes: item.notes)
            }
        }
        #endif
        guard reviewing?.id == review.id else { return }
        reviewing?.songs = songs
        reviewing?.existing = existing
        reviewing?.sheetTitles = team.sheetTitles()
        reviewing?.loading = false
    }

    /// The checked songs, onto the Songs tab for this service.
    private func write(_ songs: [TeamSong], to service: TeamService) async {
        #if DEBUG
        if team.isSample {
            team.samplePush(songs, to: service)
            pushNote = "\(songs.count)곡을 순서에 넣었습니다 (샘플 — 시트에는 쓰지 않음)."
            return
        }
        #endif
        guard let sheetId else { return }
        // Its 순서 on Plan rows: songs written to Songs would not show, under
        // a note saying they were sent (audit, 2026-11-14).
        if team.usesPlanTab(service) {
            pushNote = "이 예배의 순서는 Plan 탭에 있어 재생목록으로 한 번에 채우지 못합니다 — 「순서 추가 및 조정」에서 한 곡씩 넣어 주세요."
            return
        }
        isPushing = true
        pushNote = nil
        defer { isPushing = false }
        do {
            let existing = try await team.rawSongRows(sheetId: sheetId)
            let result = try await team.pushSongs(
                songs, to: service, sheetId: sheetId, existingRows: existing
            )
            pushNote = result.replaced > 0
                ? "\(result.written)곡을 Songs 탭에 보냈습니다. 기존 \(result.replaced)줄을 바꿨습니다."
                : "\(result.written)곡을 Songs 탭에 보냈습니다."
        } catch {
            pushNote = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Response chips

    private func tint(_ status: SignupStatus) -> Color {
        switch status {
        case .available: return .green
        case .maybe:     return .yellow
        case .declined:  return .red
        case .away:      return .orange
        }
    }

    /// "주영 인도" — a person and what they are doing.
    private func chip(
        _ name: String,
        detail: String?,
        color: Color,
        dashed: Bool = false
    ) -> some View {
        HStack(spacing: 4) {
            if dashed {
                Circle()
                    .strokeBorder(color.opacity(0.6), lineWidth: 1)
                    .frame(width: 6, height: 6)
            } else {
                Circle().fill(color).frame(width: 6, height: 6)
            }
            Text(name)
            if let detail {
                Text(detail).foregroundStyle(color.opacity(0.75))
            }
        }
        // caption2 read as a footnote on names that are the point of
        // the row. One step up, and a point of width with it.
        .font(.caption)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        // Lifted a step. At 0.14 a filled chip sat almost flat against the
        // row and the colour was doing all the work; the fill should be
        // readable as a fill.
        .background(Capsule().fill(color.opacity(dashed ? 0.11 : 0.22)))
        .foregroundStyle(color)
    }

    // MARK: - The schedule

    /// Every upcoming service as a row you can answer on.
    ///
    /// A leader plans one Sunday at a time; a member answers for several at
    /// once, usually in one sitting when the month's schedule goes up. The
    /// tab used to make that a date picker — tap a week, scroll to the
    /// parts, answer, tap the next week — when it is really one list.
    @ViewBuilder
    private var scheduleSection: some View {
        // Past services stay, above the upcoming ones, oldest first.
        //
        // They were filtered out, which threw away the only record of what
        // the team actually sang — and took the 보관 button with it, since
        // that only appears once a service has happened and the row vanished
        // the moment it did. A schedule that forgets last Sunday the instant
        // it is over is a schedule you cannot look back at.
        let future = team.services.sorted { $0.date < $1.date }
        if !future.isEmpty {
            Section {
                ForEach(future) { upcoming in
                    // A month label where the month turns, so scrolling
                    // through a quarter does not become undifferentiated.
                    if isFirstOfMonth(upcoming, in: future) {
                        monthHeader(for: upcoming, in: future)
                    }
                    if !isFolded(upcoming) {
                    scheduleRow(upcoming)
                        // Dimmed, not hidden. Last Sunday is a record, not a
                        // decision, so it should be findable without
                        // competing with the week you still have to answer.
                        .opacity(upcoming.isPast ? 0.55 : 1)
                        // No panel under every row. The list drew one behind
                        // the whole schedule, which competed with the lit
                        // panel that marks the open service — two highlights
                        // for one thing. The open one is the only one now.
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        // The row owns its own spacing, so services sit a
                        // fixed distance apart instead of floating on
                        // whatever padding the list felt like adding.
                        .listRowInsets(EdgeInsets(top: 0, leading: 8,
                                                  bottom: 0, trailing: 12))
                    if isOpen(upcoming) {
                        serviceDetailRow(upcoming)
                    }
                    }
                }
            }
        }
    }

    /// The open service's 순서, as a row of its own under the service's.
    ///
    /// It was inside the service's row, and a List cannot grow a row
    /// smoothly: it redrew the row at its new height and cross-faded the
    /// two, so the 순서 seemed to appear over the weeks below rather than
    /// open downward and push them along — the user: 자연스럽게 아래로
    /// unfold. Inserted as a row, the list slides what is below out of the
    /// way, as it does for any row.
    private func serviceDetailRow(_ upcoming: TeamService) -> some View {
        serviceDetail(upcoming)
            // One tap, one action.
            //
            // Every action under a service — 찬양만 이어 듣기, 순서
            // 추가, 순서 바꾸기, 채우기 — sits inside a single row
            // of the schedule List, and a List treats default-
            // style Buttons in one row as one tap target: they
            // ALL fired, and the last sheet set won. Pressing
            // 순서 바꾸기 opened 재생목록에서 채우기; pressing 순서
            // 추가 also started a song. Borderless makes each
            // button its own target, and propagates to every one
            // inside, including those added later.
            .buttonStyle(.borderless)
            .padding(.leading, (isWide ? 62 : 54) + 9)
            .padding(.bottom, Self.rowVerticalPadding)
            .background(
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10,
                                       style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                    .padding(.horizontal, -8)
                    .padding(.bottom, -2)
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 12))
            .id("detail-\(upcoming.id)")
    }

    /// A month, and whether its weeks are showing.
    ///
    /// This month and last arrive open, and the next service's; the rest
    /// folded; each service in them stays a closed row, only the one in hand
    /// open. A month folded or
    /// opened by its header stays that way the next time — the user: 폴드
    /// 하면 다음에는 열지 말아줘. Folded, the header says how many are in
    /// there. A month holding an open service never folds.
    private func monthHeader(for service: TeamService,
                             in list: [TeamService]) -> some View {
        let month = monthStart(service.date)
        let count = list.filter { monthStart($0.date) == month }.count
        // As shown: the month of the open service is open whatever was set.
        let folded = isFolded(service)
        return Button {
            withAnimation(.snappy(duration: 0.22)) {
                // Folding a month closes the services open in it too,
                // or the tap would change nothing on the screen.
                if !folded {
                    opened = openDays.filter { monthStart($0) != month }
                    if let open = self.service, monthStart(open.date) == month {
                        expansion = opened?.max().map { .day($0) } ?? .none
                    }
                }
                setFolded(month, !folded)
            }
        } label: {
            HStack(spacing: 8) {
                Text(service.date, format: .dateTime.year().month(.wide))
                    .font(.caption2.weight(.semibold))
                Image(systemName: folded ? "chevron.right" : "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                if folded {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.18)))
                }
                VStack { Divider() }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
        .padding(.bottom, 2)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }

    private func monthStart(_ date: Date) -> Date {
        Calendar.current.date(from:
            Calendar.current.dateComponents([.year, .month], from: date)) ?? date
    }

    /// A month holding an open service never folds, whatever was set.
    private func isFolded(_ service: TeamService) -> Bool {
        let month = monthStart(service.date)
        if openDays.contains(where: { monthStart($0) == month }) { return false }
        return isFolded(month)
    }

    /// As set by hand, else open for this month, the one before, and the
    /// one the next service is in — at the end of October next Sunday is
    /// November's, and closing it folded the month it was in.
    private func isFolded(_ month: Date) -> Bool {
        if let set = monthFolds[monthKey(month)] { return set }
        let now = monthStart(.now)
        let last = Calendar.current.date(byAdding: .month, value: -1, to: now) ?? now
        let next = team.upcoming.map { monthStart($0.date) }
        return month != now && month != last && month != next
    }

    private func setFolded(_ month: Date, _ folded: Bool) {
        var folds = monthFolds
        folds[monthKey(month)] = folded
        monthFoldsRaw = folds.sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value ? 0 : 1)" }
            .joined(separator: "\n")
    }

    private var monthFolds: [String: Bool] {
        var folds: [String: Bool] = [:]
        for line in monthFoldsRaw.split(separator: "\n") {
            let parts = line.split(separator: ":")
            guard parts.count == 2 else { continue }
            folds[String(parts[0])] = parts[1] == "0"
        }
        return folds
    }

    private func monthKey(_ month: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// The gold rule beside a week still waiting on you.
    ///
    /// Off while the gold answer track carries that on its own — two marks
    /// for one fact was more emphasis than the row needed. The drawing stays
    /// so turning it back on is one `true`.
    private static let showsNeedsAnswerBar = false

    /// Shared by the row's padding and by anything aligning to the tile, so
    /// the two cannot drift apart again.
    private static let rowVerticalPadding: CGFloat = 10

    /// What dateTile comes out at: month strip, day, weekday, and the
    /// padding around them.
    private var tileHeight: CGFloat { isWide ? 58 : 50 }

    /// The date as a calendar tile: month above, day below, the way a
    /// calendar icon reads. "Sun, Oct 4" put the least useful word first —
    /// nearly every one of these is a Sunday — and made every row start with
    /// the same three letters.
    private func dateTile(_ date: Date, isSelected: Bool) -> some View {
        VStack(spacing: 0) {
            Text(date, format: .dateTime.month(.abbreviated))
                .font(.system(size: isWide ? 11 : 10, weight: .bold))
                .textCase(.uppercase)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(isSelected ? Color.accentColor : Color.secondary)
            Text(date, format: .dateTime.day())
                .font(.system(size: isWide ? 23 : 19, weight: .semibold))
                .monospacedDigit()
            // The weekday, where a calendar icon puts it. It used to sit in
            // the detail line beside the time, which is where you look for
            // "when", not for "which day" — and on a tile it costs nothing.
            // Coloured when it is not a Sunday, which is the exception worth
            // catching.
            Text(date, format: .dateTime.weekday(.abbreviated))
                .font(.system(size: isWide ? 10 : 9, weight: .medium))
                .foregroundStyle(isSunday(date) ? Color.secondary : Color.orange)
                .padding(.bottom, 2)
        }
        .frame(width: isWide ? 52 : 44)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    /// Copies what was sung into the standing archive playlist.
    private func archive(_ service: TeamService, songs: [PlanItem]) async {
        let entries = songs.compactMap { item in
            item.videoId.map { ServiceArchive.Song(videoId: $0, title: item.title) }
        }
        let outcome = await archiveStore.archive(
            entries,
            of: service,
            // The church channel when its YouTube is connected (TeamYouTube).
            using: TeamYouTube.client(auth: auth, quota: quota, church: churchYouTube)
        )
        // Pin it to 찬양 the moment its id is known.
        //
        // The archive is created per account by findOrCreate, so there is no
        // fixed id to ship as a default — the first archive is the first
        // time anyone can know it. It is the team's standing collection of
        // what has actually been sung, which is exactly the thing worth
        // having at the top of the 찬양 tab beside the week's 콘티.
        if let outcome {
            SharedPlaylistSync.pin(
                id: outcome.playlistId,
                title: ServiceArchive.playlistTitle,
                context: modelContext
            )
        }
    }

    /// Today counts. A service is archivable from its own morning, because
    /// the tap that files the set list happens on the way home.
    /// Over: an hour and a half after it starts, which is about how long a
    /// service runs. Offered from the day itself, it appeared at midnight —
    /// eleven hours before anyone had sung anything.
    private func hasHappened(_ service: TeamService) -> Bool {
        Date() >= serviceStart(service).addingTimeInterval(90 * 60)
    }

    /// What to call somebody: the roster's name first.
    ///
    /// A signup row carries whatever name the app knew when it was written,
    /// which for a Google account is the profile name — "Juyoung Kim", not
    /// what the team calls anyone. The Members tab is where that is decided.
    private func displayName(_ signup: TeamSignup) -> String {
        if let roster = team.rosterName(for: signup.email) { return roster }
        if !signup.name.isEmpty { return signup.name }
        // Last resort, the part before the @. A full address in a chip is
        // both unreadable and wider than the chip, and it is a name the
        // person never chose.
        return signup.email.split(separator: "@").first.map(String.init)
            ?? signup.email
    }

    private func isSunday(_ date: Date) -> Bool {
        Calendar.current.component(.weekday, from: date) == 1
    }

    /// What the chip says about my own answer.
    /// The part is the schedule's when the leader has put me on one — the
    /// part my answer was filed under is only what I offered.
    private func answerLabel(_ mine: TeamSignup?, shown: SignupStatus?, service: TeamService) -> String {
        guard let shown else { return "미응답" }
        if shown == .available {
            if let me = team.rosterName(for: team.actingEmail(auth: auth, planning: planning) ?? ""),
               let parts = team.assignments(of: me).first(where: { $0.service.id == service.id })?.parts {
                return parts.joined(separator: " · ")
            }
            if let role = mine?.role, !role.isEmpty { return role }
        }
        return shown.label
    }

    /// Records one of the three answers.
    ///
    /// 가능 needs a part to be filed against: the one already chosen, else
    /// the usual one, else the first the sheet lists. The other two are true
    /// of every part at once, so they never ask.
    /// `tracked: false` from the ✓ ? ✕ control, which shows its own answer
    /// while it is written — setting `inFlight` would redraw the whole
    /// screen on each press (AnswerControl).
    private func record(_ status: SignupStatus, for upcoming: TeamService, tracked: Bool = true) async {
        let key = upcoming.id
        if rowError[key] != nil { rowError[key] = nil }
        if tracked { inFlight[key] = .some(status) }
        defer { if tracked { inFlight[key] = nil } }

        guard let sheetId else {
            rowError[key] = "팀 시트가 연결되어 있지 않습니다. 설정에서 시트를 연결하세요."
            return
        }
        guard let email = team.actingEmail(auth: auth, planning: planning) else {
            AccountPrompter.shared.ask("참석 응답을 남기려면")
            return
        }
        // Off the roster, an answer used to go through under the Google
        // profile's name — a new column on the 응답 tab for somebody the
        // team does not know. The roster first; the answer then follows.
        if team.actingOffRoster(auth: auth, planning: planning) {
            pendingAnswer = (status, upcoming)
            askToJoin(email)
            return
        }

        let existing = team.responses(for: upcoming)
            .first { team.isMe($0.email, auth: auth, planning: planning) }
        let part = [existing?.role, usualRole, team.roles.first?.name]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "참여"
        if status == .available { usualRole = part }

        // Cleared first: setAvailability only ever sets it, so an error from
        // any earlier write was read back after every later answer that
        // went through, and shown under the row as this one's.
        team.errorMessage = nil
        await team.setAvailability(
            status, service: upcoming, role: part,
            email: email, name: auth.displayName ?? email, sheetId: sheetId
        )
        if let message = team.errorMessage, message != TeamStore.accountMessage { rowError[key] = message }
        Toast.shared.sheet(team.errorMessage.map { "응답을 저장하지 못했습니다 — \($0)" },
                           saved: "\(RosterMessage.day(upcoming.date)) \(status.label) — 시트에 저장됨")
    }

    /// Takes the answer back, under every address that is me.
    private func clearAnswer(for upcoming: TeamService, tracked: Bool = true) async {
        let key = upcoming.id
        if rowError[key] != nil { rowError[key] = nil }
        if tracked { inFlight[key] = .some(nil) }
        defer { if tracked { inFlight[key] = nil } }

        guard let sheetId else {
            rowError[key] = "팀 시트가 연결되어 있지 않습니다. 설정에서 시트를 연결하세요."
            return
        }
        let ok = await team.clearAvailability(
            service: upcoming,
            emails: team.myAddresses(auth: auth, planning: planning),
            sheetId: sheetId
        )
        if !ok {
            rowError[key] = team.errorMessage
                ?? "응답을 취소하지 못했습니다. 시트에 쓰지 못했습니다."
        }
        Toast.shared.sheet(ok ? nil : rowError[key],
                           saved: "\(RosterMessage.day(upcoming.date)) 응답 취소 — 시트에 저장됨")
    }

    /// The two parts a service cannot happen without, in the order they are
    /// always shown. Fixed rather than read from the sheet's Order column,
    /// so the row does not reshuffle as the sheet is edited.
    private static let keyRoleNames = ["인도", "반주"]

    /// Those two as the sheet names them — a chip says 「Keys 미지정」 on a
    /// sheet that calls the part Keys.
    private var coreNames: [String] {
        Self.keyRoleNames.map { core in
            team.roleColumns.sorted { $0.value < $1.value }.map(\.key).first { PartAliases.matches($0, core) }
                ?? team.roles.first { PartAliases.matches($0.name, core) }?.name
                ?? core
        }
    }

    /// The column the 순서's ▶ buttons stand in.
    private static let playColumn: CGFloat = 34
    /// The 순서 row's buttons share one height, so they line up.
    private static let rowButtonHeight: CGFloat = 32

    /// What a tapped chip was about: a part, a person, or both.
    struct AssignmentTarget: Identifiable {
        let service: TeamService
        let role: String?
        let person: String?
        var id: String { "\(service.id)-\(role ?? "")-\(person ?? "")" }
    }

    /// Somebody on a part, by their own answer or by the leader's plan.
    private struct Holder {
        let role: String
        let who: String
        /// Set only when they answered, which is what makes the chip green
        /// rather than the orange of a plan they have not agreed to.
        let signupId: String?
        /// Their answer: put on 인도 and said 어려움 is a gap the leader
        /// must see, on the chip that says 인도.
        let status: SignupStatus?
        /// The part, numbered when it has more than one person: VOCAL1.
        var label: String
    }

    /// Everyone on every part for a service, and which of 인도 and 반주 has
    /// nobody.
    ///
    /// WHY A LIST, NOT A NAME PER PART: any part can have several people —
    /// two on VOCAL, two on 건반 — and the row kept one per part, so the
    /// second answer or assignment simply was not shown. Each part's people
    /// come from their answers first — somebody saying "I will" is a
    /// stronger fact than a name typed into a plan — and then from the
    /// schedule's cell, which may hold several names. A part with more than
    /// one is numbered, 보컬1 and 보컬2, so the chips say who is which.
    ///
    /// Parts are matched through PartAliases, so a sheet that writes 인도자
    /// or Piano answers for 인도 and 반주.
    private func holders(_ service: TeamService, _ answers: [TeamSignup]) -> (holders: [Holder], missing: [String]) {
        var groups: [(role: String, people: [(who: String, answer: TeamSignup?)])] = []
        func group(_ role: String) -> Int {
            if let index = groups.firstIndex(where: { PartAliases.matches($0.role, role) }) { return index }
            groups.append((role, []))
            return groups.count - 1
        }
        func samePerson(_ a: String, _ b: String) -> Bool {
            let x = a.replacingOccurrences(of: " ", with: ""), y = b.replacingOccurrences(of: " ", with: "")
            return x == y || (min(x.count, y.count) >= 2 && (x.contains(y) || y.contains(x)))
        }
        func answer(of name: String) -> TeamSignup? {
            answers.first { samePerson(displayName($0), name) || samePerson($0.name, name) }
        }
        // 인도 and the keys first, by the sheet's own words for them (Keys,
        // 건반 …), then the schedule's columns in its own order.
        let core = coreNames
        for role in core { _ = group(role) }
        for role in team.roleColumns.sorted(by: { $0.value < $1.value }).map(\.key) { _ = group(role) }

        // ONE PERSON, ONE PLACE. The schedule's cell — the leader's
        // decision — places a person, and their answer only colours it.
        // An answer used to be placed by the part it was filed under as
        // well, so 「가능」 under Keys and then 인도 from the leader showed
        // the same person twice; on the 응답 tab, where an answer has no
        // part until the next reload, as a bare green name beside the
        // orange 인도. In column order, then by name: a dictionary's own
        // order changes from one launch to the next, and so did the chips'.
        let planned = service.assignments.sorted {
            (team.roleColumns[$0.key] ?? .max, $0.key) < (team.roleColumns[$1.key] ?? .max, $1.key)
        }
        var placed: [String] = []
        for (role, cell) in planned {
            let index = group(role)
            for name in TeamSheet.names(inCell: cell)
            where !groups[index].people.contains(where: { samePerson($0.who, name) }) {
                let said = answer(of: name)
                groups[index].people.append((said.map(displayName) ?? name, said))
                if let said { placed.append(said.id) }
            }
        }
        // Then whoever said yes for a part and is not on the schedule yet.
        for answer in answers where answer.status == .available && !answer.role.isEmpty
            && !placed.contains(answer.id) {
            groups[group(answer.role)].people.append((displayName(answer), answer))
        }
        var out: [Holder] = []
        for group in groups {
            for (number, person) in group.people.enumerated() {
                out.append(Holder(role: group.role, who: person.who, signupId: person.answer?.id,
                                  status: person.answer?.status,
                                  label: group.people.count > 1 ? "\(group.role)\(number + 1)" : group.role))
            }
        }
        let missing = core.filter { role in !out.contains { PartAliases.matches($0.role, role) } }
        return (out, missing)
    }

    private func isFirstOfMonth(_ service: TeamService, in list: [TeamService]) -> Bool {
        guard let index = list.firstIndex(where: { $0.id == service.id }) else { return false }
        guard index > 0 else { return true }
        return !Calendar.current.isDate(list[index - 1].date,
                                        equalTo: service.date, toGranularity: .month)
    }

    /// One service: the date on the left, the service and my answer on the
    /// first line, who else is in on the second, and the 순서 below when it
    /// is open.
    ///
    /// The date tile is the row's left gutter and nothing else sits in that
    /// column, so the tiles line up straight down the list and the schedule
    /// reads as one run of weeks. Previously the answer control shared the
    /// first line with the tile and the chips hung below the whole row, so
    /// every row was a different shape and the dates wandered.
    private func scheduleRow(_ upcoming: TeamService) -> some View {
        let answers = team.responses(for: upcoming)
        let mine = answers.first { team.isMe($0.email, auth: auth, planning: planning) }
        let open = isOpen(upcoming)
        let shown = inFlight[upcoming.id] ?? mine?.status
        let needsAnswer = shown == nil && !upcoming.isPast

        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                // The whole head of the row opens it — the space between,
                // and the chips of anyone who cannot assign — not only the
                // tile and the name; the answer, the part menu and a
                // leader's chips keep their own taps.
                VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 10) {
                    // The tile and the service name are one target. The tile
                    // sat outside the button and did nothing when pressed —
                    // which is the part of the row a finger goes to first,
                    // because it is the part that looks like a thing.
                    Button { toggle(upcoming) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            dateTile(upcoming.date, isSelected: open)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(upcoming.title)
                                        .font(.subheadline.weight(open ? .semibold : .regular))
                                        .lineLimit(1)
                                        // Bold at once, not cross-faded:
                                        // the two weights showed through
                                        // each other while it opened.
                                        .transaction { $0.animation = nil }
                                    Image(systemName: open ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.tint)
                                }
                                // Time and place, and nothing else.
                                //
                                // There used to be a "0/6" here: roles filled
                                // over roles that exist. It counted the
                                // Schedule tab's assignment columns, which is
                                // not where anyone answers — so it read 0/6
                                // on a week four people had already said yes
                                // to. The chips on the next line say who is
                                // in, by name, which is the thing that was
                                // being approximated.
                                HStack(spacing: 6) {
                                    if let time = upcoming.time { Text(time) }
                                    if let where_ = upcoming.location { Text("· \(where_)") }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                                // What this Sunday is about, from the church
                                // sheet. On the closed row because it is the
                                // question asked of a service you have not
                                // opened; 헌신찬양 waits inside, where the
                                // 순서 it belongs beside is.
                                if let note = team.churchNote(for: upcoming),
                                   let sermon = note.sermonTitle ?? note.passage {
                                    Text([sermon, note.sermonTitle == nil ? nil : note.passage]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            // Fixed on iPad so the chips beside it start at
                            // the same x on every row; elastic on a phone,
                            // where it is the only thing on the line.
                            .frame(maxWidth: isWide ? 230 : .infinity,
                                   alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: isWide, vertical: false)

                    if isWide {
                        chipsLine(upcoming, answers: answers, open: open)
                        Spacer(minLength: 8)
                    }

                    answerControl(upcoming, mine: mine,
                                  shown: shown, needsAnswer: needsAnswer)
                }

                if !isWide {
                    chipsLine(upcoming, answers: answers, open: open)
                        .padding(.leading, 54)
                }
                }
                .contentShape(Rectangle())
                .onTapGesture { toggle(upcoming) }

                // Why this row's answer did not take, where the answer was
                // given. It used to land in a section at the very bottom of a
                // schedule that runs months deep, which for a failure you are
                // looking straight at is the same as saying nothing.
                if let message = rowError[upcoming.id] {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .padding(.leading, isWide ? 62 : 54)
                }

            }
        }
        .padding(.top, Self.rowVerticalPadding)
        .padding(.bottom, open ? 7 : Self.rowVerticalPadding)
        .padding(.leading, 9)
        // The open service stands slightly off the page.
        //
        // Its 순서 sits inside it, so without a boundary the detail read as
        // loose rows belonging to the whole list rather than to one Sunday.
        // A lit panel rather than a border: it says "this one" without
        // drawing a box around half the screen. Its top half here, the rest
        // under the 순서 row below — see serviceDetailRow.
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: open ? 0 : 10,
                                   bottomTrailingRadius: open ? 0 : 10, topTrailingRadius: 10,
                                   style: .continuous)
                .fill(open ? Color.primary.opacity(0.10) : Color.clear)
                .padding(.horizontal, -8)
                .padding(.top, -2)
                .padding(.bottom, open ? 0 : -2)
        )
        // A rule down the edge of a week still waiting on you.
        //
        // The space is reserved on every row, painted on only some, so the
        // date tiles still start at the same x all the way down — the column
        // is the thing that makes the month scannable, and a bar that pushed
        // some rows sideways would cost more than it bought.
        .overlay(alignment: .topLeading) {
            // Off for now — see showsNeedsAnswerBar.
            //
            // Its height and offset were hand-numbers that stopped matching
            // the tile the moment the row's padding changed, so it sat a few
            // points high and short of the tile it was meant to mark. Tied
            // to the same numbers the tile uses now, rather than guessed.
            if Self.showsNeedsAnswerBar, needsAnswer {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: tileHeight)
                    .padding(.top, Self.rowVerticalPadding)
            }
        }
        .id(Calendar.current.startOfDay(for: upcoming.date))
    }

    /// Answering happens on the week it is about — and can be taken back
    /// there too. Plans change, and an answer you cannot withdraw is one
    /// people stop giving honestly.
    ///
    /// The menu picks the part in one gesture. It used to open a sheet: tap
    /// the chip, wait for the sheet, pick a part, close it, then find the
    /// switch — five steps to say "I'll lead". A part IS the answer, so
    /// choosing one from the menu answers as well.
    ///
    /// The switch stays for the thing it is good at: in or out, without
    /// thinking about which part.
    private func answerControl(_ upcoming: TeamService,
                               mine: TeamSignup?,
                               shown: SignupStatus?,
                               needsAnswer: Bool) -> some View {
        let key = upcoming.id
        return HStack(spacing: 8) {
            Menu {
                if team.usesGrid {
                    // On the 응답 tab an answer is only that — the part is
                    // the leader's, on Schedule. Said, not offered.
                    Section(mine?.role.isEmpty == false ? "배정된 파트: \(mine!.role)" : "응답") {
                        ForEach([SignupStatus.available, .maybe, .declined, .away], id: \.self) { status in
                            Button {
                                Task { await answer(status, for: upcoming, role: nil) }
                            } label: {
                                if shown == status { Label(status.label, systemImage: "checkmark") } else { Text(status.label) }
                            }
                        }
                    }
                } else {
                Section("맡을 파트") {
                    ForEach(team.roles) { role in
                        Button {
                            Task { await choose(role.name, for: upcoming) }
                        } label: {
                            if shown == .available, mine?.role == role.name {
                                Label(role.name, systemImage: "checkmark")
                            } else {
                                Text(role.name)
                            }
                        }
                    }
                }
                }
                // Only the part lives in here now. 어려움 and 자리비움 were in
                // this menu, which is labelled 맡을 파트 and shaped like a
                // picker — asking "which part are you not doing?" to say you
                // cannot come. They are buttons of their own below.
                Section {
                    if mine != nil {
                        Button(role: .destructive) {
                            Task { await clearAnswer(for: upcoming) }
                        } label: { Label("응답 취소", systemImage: "arrow.uturn.backward") }
                    }
                    Button {
                        responding = upcoming
                    } label: { Label("누가 뭘 맡았는지 보기", systemImage: "person.2") }
                }
            } label: {
                HStack(spacing: 3) {
                    if let shown {
                        Circle().fill(tint(shown)).frame(width: 6, height: 6)
                    }
                    Text(answerLabel(mine, shown: shown, service: upcoming))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(shown.map { tint($0).opacity(0.16) }
                                   ?? Color(.secondarySystemBackground))
                )
                .foregroundStyle(shown.map { tint($0) } ?? Color.secondary)
            }
            .disabled(team.isReadOnly)

            // Three answers, three segments, all three visible.
            //
            // A switch has two positions and there are three things to say —
            // yes, not sure, no — so "off" was carrying both "I cannot come"
            // and "I have not answered", which are opposite things to a
            // leader looking for a gap.
            //
            // They sit in a trough rather than floating free. Three outlined
            // glyphs on the page read as status being REPORTED; the same
            // three in a track, with one of them raised, read as a choice
            // being OFFERED. That is the whole difference between a row that
            // looks informative and a row that looks like a question.
            // An unanswered week wears the accent until it is answered.
            //
            // A grey track reads the same whether you have answered or not,
            // so a schedule of unanswered weeks was as quiet as a schedule
            // of finished ones — and the screen exists to collect answers.
            // Tinted, the rows still waiting on you are the loud ones and
            // the done ones recede. Only for weeks still ahead: nothing is
            // owed on a Sunday that has already happened.
            AnswerControl(saved: mine?.status, isPast: upcoming.isPast, isReadOnly: team.isReadOnly,
                          tint: tint) { status in
                if let status { await record(status, for: upcoming, tracked: false) }
                else { await clearAnswer(for: upcoming, tracked: false) }
            }
            .id(upcoming.id)
        }
        .layoutPriority(1)
        // A Sunday that has happened is a record, not a question.
        //
        // The control stayed live on past weeks, so a mis-tap while scrolling back
        // through the season rewrote who had been there — and the answer it
        // overwrote was the only record of it. Nothing is owed on a service
        // that is over, and nothing should be changeable about it either.
        .disabled(upcoming.isPast)
        .opacity(upcoming.isPast ? 0.45 : 1)
    }

    /// Picking a part is answering: one gesture, not a sheet and a switch.
    private func choose(_ role: String, for upcoming: TeamService) async {
        guard let sheetId else { return }
        guard let email = team.actingEmail(auth: auth, planning: planning) else {
            AccountPrompter.shared.ask("참석 응답을 남기려면")
            return
        }
        usualRole = role
        // On the row at once; the sheet after (see record).
        inFlight[upcoming.id] = .some(.available)
        defer { inFlight[upcoming.id] = nil }
        team.errorMessage = nil
        await team.setAvailability(
            .available, service: upcoming, role: role,
            email: email, name: auth.displayName ?? email, sheetId: sheetId
        )
        Toast.shared.sheet(team.errorMessage.map { "응답을 저장하지 못했습니다 — \($0)" },
                           saved: "\(RosterMessage.day(upcoming.date)) \(role) 가능 — 시트에 저장됨")
    }

    private func answer(_ status: SignupStatus,
                        for upcoming: TeamService, role: String?) async {
        guard let sheetId, let email = team.actingEmail(auth: auth, planning: planning)
        else { return }
        if team.actingOffRoster(auth: auth, planning: planning) {
            pendingAnswer = (status, upcoming)
            askToJoin(email)
            return
        }
        // Declining does not need a part — "I cannot come" is true of every
        // part at once. It used to open the picker and ask which one you
        // were not doing.
        let part = (role?.isEmpty == false ? role!
                    : (usualRole.isEmpty ? (team.roles.first?.name ?? "참여") : usualRole))
        inFlight[upcoming.id] = .some(status)
        defer { inFlight[upcoming.id] = nil }
        team.errorMessage = nil
        await team.setAvailability(
            status, service: upcoming, role: part,
            email: email, name: auth.displayName ?? email, sheetId: sheetId
        )
        Toast.shared.sheet(team.errorMessage.map { "응답을 저장하지 못했습니다 — \($0)" },
                           saved: "\(RosterMessage.day(upcoming.date)) \(status.label) — 시트에 저장됨")
    }

    /// 인도 then 반주 then everyone else: the two parts that decide whether a
    /// service can happen lead the line, in that order, whether or not anyone
    /// has them. An empty 인도 is the most important thing on the row, and it
    /// cannot be the absence of a chip.
    private func chipsLine(_ upcoming: TeamService,
                           answers: [TeamSignup],
                           open: Bool) -> some View {
        let pending = team.pendingNames(for: upcoming)
        let staffed = holders(upcoming, answers)
        let spokenFor = Set(staffed.holders.compactMap(\.signupId))
        let rest = answers.filter { !spokenFor.contains($0.id) }

        // Wrapping on both sizes.
        //
        // iPad used to keep them on one scrolling line so every row stayed
        // the same height, which made the month scannable — but it also hid
        // half the team behind a scroll nobody tries, on the row whose job is
        // to say who is on. Seeing everyone beats rows of equal height.
        return ChipFlow { chips(upcoming, staffed, rest, pending, open: open) }
    }

    /// Whether this account may put other people's names on the schedule.
    /// See TeamStore.canAssign — this is the team's own decision, not a
    /// security boundary, and the sheet remains the thing that enforces.
    private var canAssign: Bool {
        team.canAssign(email: team.actingEmail(auth: auth, planning: planning))
    }

    /// A chip a leader can act on, wrapped so it opens the assignment sheet
    /// — in one tap, on a closed row as on an open one; the user: 파트나
    /// 응답을 탭할 때는 unfold가 아니라 한번에. For anyone who cannot
    /// assign, a chip is part of the row and a tap opens it.
    ///
    /// onTapGesture rather than a Button: these sit inside a row that is
    /// itself a Button, and nesting them swallowed the tap entirely — the
    /// same trap this project has now hit on playlist rows, the player queue
    /// and the pinned videos.
    @ViewBuilder
    private func assignable(_ service: TeamService,
                            role: String?,
                            person: String?,
                            @ViewBuilder _ content: () -> some View) -> some View {
        // Same rule as the answer control: a Sunday that has happened is a
        // record. Re-assigning it by mis-tap would rewrite who actually led.
        if canAssign, !service.isPast {
            content()
                .contentShape(Capsule())
                .onTapGesture {
                    assigning = AssignmentTarget(
                        service: service,
                        // The chip says 인도; the sheet's column may say
                        // 인도자. Resolve to the sheet's spelling here so the
                        // picker opens on a part that actually exists.
                        role: role.flatMap { team.scheduleRoleName(matching: $0) } ?? role,
                        person: person
                    )
                }
        } else {
            content()
        }
    }

    @ViewBuilder
    private func chips(_ service: TeamService,
                       _ staffed: (holders: [Holder], missing: [String]),
                       _ rest: [TeamSignup],
                       _ pending: [String],
                       open: Bool) -> some View {
        ForEach(staffed.missing, id: \.self) { role in
            assignable(service, role: role, person: nil) {
                chip("\(role) 미지정", detail: nil, color: .red)
            }
        }
        ForEach(Array(staffed.holders.enumerated()), id: \.offset) { _, holder in
            // Green when they answered for it, orange and dashed when it is
            // only the leader's plan and they have not said yes yet.
            assignable(service, role: holder.role, person: nil) {
                chip(holder.who,
                     detail: holder.status.map { $0 == .available ? holder.label : "\(holder.label) · \($0.label)" }
                        ?? holder.label,
                     color: holder.status.map(tint) ?? .orange,
                     dashed: holder.signupId == nil)
            }
        }
        ForEach(rest) { answer in
            // "주영 인도" reads as a fact about Sunday.
            // "주영 가능" reads as a form someone filled in.
            assignable(service, role: nil, person: displayName(answer)) {
                chip(
                    displayName(answer),
                    detail: answer.status == .available
                        ? (answer.role.isEmpty ? nil : answer.role)
                        : answer.status.label,
                    color: tint(answer.status)
                )
            }
        }
        // Closed, the people who have not answered are one chip saying how
        // many; open, they are named.
        //
        // Just the name was right — the hollow grey ring already says "has
        // not answered", so the word was restating the style. But on a team
        // of seven the names alone still ran to three rows on a phone, and
        // most of them were people who have done nothing. The ones who
        // ANSWERED are the news; the count is enough for the rest until you
        // open the week and want to chase someone.
        if open {
            ForEach(pending, id: \.self) { who in
                assignable(service, role: nil, person: who) {
                    chip(who, detail: nil, color: .secondary, dashed: true)
                }
            }
        } else if !pending.isEmpty {
            chip("미응답 \(pending.count)", detail: nil,
                 color: .secondary, dashed: true)
        }
    }

    /// A chart the team has already made for this song, matched on title.
    private func existingSheet(forTitle title: String) -> SavedSong? {
        let needle = title.trimmingCharacters(in: .whitespaces)
        guard needle.count >= 2 else { return nil }
        return sheets.first { $0.title.contains(needle) || needle.contains($0.title) }
    }

    private func setAvailability(_ value: SignupStatus, _ service: TeamService, _ role: TeamRole) async {
        guard let sheetId else { return }
        guard let email = team.actingEmail(auth: auth, planning: planning) else {
            AccountPrompter.shared.ask("참석 응답을 남기려면")
            return
        }
        await team.setAvailability(
            value,
            service: service,
            role: role.name,
            email: email,
            name: auth.displayName ?? email,
            sheetId: sheetId
        )
    }
}

/// The 순서's chart buttons — a song's 악보, 콘티 생성, 전체 악보 — drawn
/// alike, so they read as one kind of thing. Not a Label: in a list row a
/// Label takes the row's icon column and spreads apart.
private struct ChartBadge: View {
    let text: String
    let systemImage: String
    var tint: Color = .accentColor
    /// The service's own — 콘티 생성, 전체 악보 — stand larger than a
    /// song's: they act on the whole set, and are reached for first.
    var large = false
    /// Outlined in dashes: no chart yet, a place to add one.
    var dashed = false

    var body: some View {
        HStack(spacing: large ? 5 : 3) {
            Image(systemName: systemImage)
            if !text.isEmpty { Text(text) }
        }
        .font(large ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, large ? 14 : (text.isEmpty ? 8 : 9)).padding(.vertical, large ? 9 : 5)
        .background {
            if dashed {
                Capsule().strokeBorder(tint.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
            } else {
                Capsule().fill(tint.opacity(0.15))
            }
        }
    }
}

/// ✓ ? ✕ for one service: three segments in a track, one highlight that
/// slides to the answer. Pressing the chosen one takes the answer back.
///
/// WHY ITS OWN VIEW: the answer being written used to live in the screen's
/// own state, so every press redrew all of 예배 준비 — every week, every
/// 순서, every chart lookup — in the same frame the highlight started to
/// move, and again when the sheet answered. On a phone that was the stutter.
/// Here a press redraws three buttons.
///
/// WHY IT NEVER WAITS: the sheet takes a read and a write per answer, and
/// taps were refused until both came back, so a second tap in that second
/// did nothing. Now the highlight moves at once, and taps made while one
/// answer is being written are kept — the last one is what is written next.
private struct AnswerControl: View {
    /// What the sheet holds for me.
    let saved: SignupStatus?
    let isPast: Bool
    let isReadOnly: Bool
    let tint: (SignupStatus) -> Color
    /// Writes an answer; nil takes it back.
    let send: (SignupStatus?) async -> Void

    /// The answer pressed, until the sheet has it. `.some(nil)` is a
    /// taken-back answer.
    @State private var picked: SignupStatus??
    @State private var sending = false
    @State private var queued: SignupStatus??
    /// The answer under a finger sliding along the track, until it lifts.
    @State private var sliding: SignupStatus?
    /// When a slide last ended: the segment it started on is released at
    /// the same moment and would answer again, as a tap.
    @State private var slidAt: Date?

    private static let order: [SignupStatus] = [.available, .maybe, .declined]
    private static let symbols = ["checkmark", "questionmark", "xmark"]
    private static let width: CGFloat = 34

    private var shown: SignupStatus? { sliding ?? picked ?? saved }
    // An unanswered week wears the accent until it is answered. A grey
    // track reads the same whether you have answered or not, and the screen
    // exists to collect answers. Only for weeks still ahead.
    private var needsAnswer: Bool { shown == nil && !isPast }

    var body: some View {
        let at = shown.flatMap { Self.order.firstIndex(of: $0) }
        HStack(spacing: 0) {
            ForEach(Array(Self.order.enumerated()), id: \.offset) { index, status in
                segment(status, symbol: Self.symbols[index])
            }
        }
        // Slid like a switch, as well as tapped: the highlight follows the
        // finger along the track and the answer is the one it lifts on.
        // A UIKit pan that starts only when the finger moves sideways: a
        // SwiftUI drag here held the list still for a swipe up or down that
        // began on the track.
        .modifier(Slide(enabled: !isReadOnly, width: Self.width, count: Self.order.count) { index in
            guard let index else {
                guard let status = sliding else { return }
                sliding = nil
                slidAt = .now
                if status != (picked ?? saved) { commit(status) }
                return
            }
            let status = Self.order[index]
            guard status != sliding else { return }
            if sliding != nil { UISelectionFeedbackGenerator().selectionChanged() }
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { sliding = status }
        })
        // One highlight behind the three, moved to the answer.
        .background(alignment: .leading) {
            Capsule()
                .fill(shown.map(tint) ?? Color.clear)
                .frame(width: Self.width, height: 28)
                .offset(x: CGFloat(at ?? 0) * Self.width)
                .opacity(at == nil ? 0 : 1)
        }
        .allowsHitTesting(!isReadOnly)
        .padding(2)
        .background(
            Capsule().fill(needsAnswer ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill))
        )
        .overlay(
            Capsule().strokeBorder(needsAnswer ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.10),
                                   lineWidth: needsAnswer ? 1 : 0.5)
        )
        // The sheet caught up, or said no: the highlight goes where it says,
        // sliding too.
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: saved)
    }

    private func segment(_ status: SignupStatus, symbol: String) -> some View {
        let isOn = shown == status
        return Button { press(status) } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                // Solid when chosen. Yellow needs a dark glyph; the other
                // two carry white.
                .foregroundStyle(isOn
                                 ? (status == .maybe ? Color.black : Color.white)
                                 : (needsAnswer ? Color.accentColor.opacity(0.85) : Color.secondary))
                .frame(width: Self.width, height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(status.label)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private func press(_ status: SignupStatus) {
        if let slidAt, Date.now.timeIntervalSince(slidAt) < 0.4 { return }
        commit(shown == status ? nil : status)
    }

    private func commit(_ target: SignupStatus?) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { picked = .some(target) }
        UISelectionFeedbackGenerator().selectionChanged()
        if sending {
            queued = .some(target)
        } else {
            Task { await write(target) }
        }
    }

    /// Writes, then whatever was pressed meanwhile — the last press only.
    private func write(_ first: SignupStatus?) async {
        sending = true
        var next = first
        var written: SignupStatus?? = nil
        while written != .some(next) {
            await send(next)
            written = .some(next)
            if let later = queued {
                queued = nil
                next = later
            }
        }
        sending = false
        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { picked = nil }
    }
}

/// AnswerControl's slide: the segment under the finger as it moves, nil
/// when it lifts. Nothing before iOS 18, where taps still answer.
private struct Slide: ViewModifier {
    let enabled: Bool
    let width: CGFloat
    let count: Int
    let moved: (Int?) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), enabled {
            content.gesture(SidewaysPan { x in
                moved(x.map { min(max(Int($0 / width), 0), count - 1) })
            })
        } else {
            content
        }
    }
}

/// A pan that begins only when it is more sideways than up or down, so the
/// list keeps every vertical swipe.
@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Where the finger is along the view; nil when it lifts.
    let moved: (CGFloat?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: moved(context.converter.localLocation.x)
        case .ended, .cancelled, .failed: moved(nil)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}
