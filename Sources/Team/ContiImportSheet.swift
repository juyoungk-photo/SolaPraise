//
//  ContiImportSheet.swift
//  SolaPraise
//
//  「받은 콘티 PDF로 순서 만들기」: a 콘티 someone else made, read into
//  songs (ContiImportReader) and shown before anything is written — the
//  songs found, each one's pages, and which need a look. On the button,
//  in one go: the PDF goes up as this service's 콘티, the songs go into
//  the 순서 marked 「확인 중」 (ToConfirm), and which page is which song is
//  shared with the team, as 곡별 페이지 지정 does.
//
//  WHY 확인 중: the leader did not choose these songs one by one (user,
//  2026-11-22); the team sees them on the sheet as not yet settled until
//  the leader confirms them on the 순서.
//

import SwiftUI
import PDFKit

struct ContiImportJob: Identifiable {
    let id = UUID()
    let service: TeamService
    let data: Data
    let name: String
    let result: ContiImportReader.Result
}

struct ContiImportSheet: View {
    let job: ContiImportJob
    let sheetId: String

    @EnvironmentObject private var team: TeamStore
    @EnvironmentObject private var auth: GoogleAuthManager
    @EnvironmentObject private var planning: PlanningAuth
    @Environment(\.dismiss) private var dismiss
    @State private var left: Set<Int> = []
    @State private var thumbnails: [Int: UIImage] = [:]
    @State private var working = false
    @State private var note: String?

    private var songs: [ContiImport.Song] { job.result.songs }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        row(song, index: index)
                    }
                } header: {
                    Text("\((job.name as NSString).deletingPathExtension) · \(job.result.pageCount)쪽")
                } footer: {
                    Text("곡은 모두 「확인 중」으로 순서에 들어갑니다. 팀원도 시트와 앱에서 확인 중인 순서로 봅니다. 순서에서 「모두 확인」을 누르면 확정됩니다. PDF는 이 예배의 콘티로 올라가고, 어느 쪽이 어느 곡인지도 팀과 함께 봅니다.")
                }
                if songs.contains(where: { !$0.sure }) {
                    Section {
                        Label("주황색 곡은 제목을 확실히 읽지 못했습니다. 순서에 넣은 뒤 「곡별 페이지 지정」에서 고칠 수 있습니다.",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if let note {
                    Section { Text(note).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("받은 콘티로 순서 만들기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("순서에 넣기") { Task { await put() } }
                            .disabled(songs.count == left.count)
                    }
                }
            }
            .interactiveDismissDisabled(working)
            .task { makeThumbnails() }
        }
    }

    private func row(_ song: ContiImport.Song, index: Int) -> some View {
        let taken = !left.contains(index)
        let already = team.plan(for: job.service).contains { $0.kind == .song && PlanSongTitle.sameSong($0.title, song.title) }
        return Button {
            if taken { left.insert(index) } else { left.remove(index) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: taken ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(taken ? Color.accentColor : Color.secondary)
                Group {
                    if let image = song.pages.first.flatMap({ thumbnails[$0] }) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Color(.secondarySystemBackground)
                    }
                }
                .frame(width: 44, height: 58)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(.quaternary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(song.sure ? Color.primary : Color.orange)
                    Text(pages(song.pages))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if already {
                        Text("이미 순서에 있어 건너뜁니다").font(.caption).foregroundStyle(.secondary)
                    } else if let doubt = song.doubt {
                        Text(doubt).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 「1쪽」, 「2–3쪽」.
    private func pages(_ pages: [Int]) -> String {
        guard let first = pages.first, let last = pages.last else { return "" }
        return first == last ? "\(first + 1)쪽" : "\(first + 1)–\(last + 1)쪽"
    }

    private func makeThumbnails() {
        guard thumbnails.isEmpty, let document = PDFDocument(data: job.data) else { return }
        for song in songs {
            guard let first = song.pages.first, let page = document.page(at: first) else { continue }
            thumbnails[first] = page.thumbnail(of: CGSize(width: 88, height: 116), for: .mediaBox)
        }
    }

    /// The PDF up as the service's 콘티, the songs into the 순서 marked 확인
    /// 중, and the pages shared — in that order, stopping at the first
    /// failure and saying it.
    private func put() async {
        working = true
        defer { working = false }
        note = nil
        let service = job.service
        let who = team.actingEmail(auth: auth, planning: planning) ?? ""
        let filed = { team.attachments(for: service).last { $0.belongsToService && $0.name == job.name } }
        if filed() == nil, let failure = await team.attach(data: job.data, name: job.name, mimeType: "application/pdf",
                                                           song: "", to: service, sheetId: sheetId, by: who) {
            note = "PDF를 올리지 못했습니다: \(failure)"
            return
        }
        var map: [Int: String] = [:]
        var added = 0
        for (index, song) in songs.enumerated() {
            guard !left.contains(index) else {
                for page in song.pages { map[page] = "" }
                continue
            }
            switch await team.appendSong(title: song.title, videoId: nil, key: nil,
                                         notes: ToConfirm.marker, to: service, sheetId: sheetId) {
            case .added:
                added += 1
                for page in song.pages { map[page] = song.title }
            case .alreadyThere:
                for page in song.pages { map[page] = song.title }
            case .misplaced:
                note = "「\(song.title)」이(가) 시트의 다른 자리에 들어갔습니다. 시트를 확인해 주세요."
                return
            case .failed(let message):
                note = "「\(song.title)」을(를) 넣지 못했습니다: \(message)"
                return
            }
        }
        // A tab with no Notes column takes the songs but not the mark:
        // said, not left to look settled.
        let unmarked = added > 0 && !team.plan(for: service).contains { ToConfirm.isMarked($0.notes) }
        if let file = filed() {
            ScoreFileCache.save(job.data, for: file.fileId)
            ContiPages.setManual(map, for: file.fileId, count: job.result.pageCount)
            #if DEBUG
            let sample = team.isSample
            #else
            let sample = false
            #endif
            if !sample, case .failure = await team.sharePageAssignment(fileId: file.fileId, pages: map) {
                note = "순서에는 넣었지만 곡별 페이지를 팀과 나누지 못했습니다. 「곡별 페이지 지정」에서 다시 저장해 주세요."
                return
            }
        }
        if unmarked {
            note = "곡은 순서에 넣었지만, 시트에 Notes(비고) 열이 없어 「확인 중」 표시는 적지 못했습니다."
            return
        }
        dismiss()
    }
}
