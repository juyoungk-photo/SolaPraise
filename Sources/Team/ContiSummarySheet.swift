//
//  ContiSummarySheet.swift
//  SolaPraise
//
//  순서 요약 보내기: the paragraph ContiSummary writes, open to edit before
//  it is copied or sent — a rehearsal not on the sheet, a word the leader
//  wants added, is typed in here rather than in the chat afterwards.
//

import SwiftUI
import UIKit

struct ContiSummaryDraft: Identifiable {
    let id = UUID()
    let text: String
}

struct ContiSummarySheet: View {
    let draft: ContiSummaryDraft

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: {
                        Label(copied ? "복사됨" : "복사", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        SharePresenter.present(items: [text])
                    } label: {
                        Label("보내기", systemImage: "paperplane").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                Text("보내기 전에 고칠 수 있습니다. 팀연습은 시트에 있을 때만 들어갑니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("순서 요약")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
            .onAppear { text = draft.text }
            .onChange(of: text) { copied = false }
        }
        // Tall: on iPad a medium sheet hid the paragraph's last lines.
        .presentationDetents([.large])
    }
}
