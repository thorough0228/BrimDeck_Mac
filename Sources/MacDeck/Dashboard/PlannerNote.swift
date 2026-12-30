import SwiftUI

/// A date has one active editor across screens. A new field always starts with
/// the current draft. Delayed setters from the previous field are ignored.
@MainActor
final class PlanDrafts: ObservableObject {
    private struct Draft {
        var text: String
        var error: String?
    }
    @Published private var pending: [Date: Draft] = [:]
    @Published private var owners: [Date: UUID] = [:]
    private var jobs: [Date: Task<Void, Never>] = [:]
    private var realFailures: [Date: Draft] = [:]

    func text(_ day: Date, planner: PlannerModel) -> String {
        pending[day]?.text ?? planner.note(on: day)
    }

    func hasChanges(_ day: Date) -> Bool { pending[day] != nil }
    func failure(_ day: Date) -> String? { pending[day]?.error }
    func editing(_ date: Date, owner: UUID) -> Bool { owners[date] == owner }

    func begin(_ date: Date, owner: UUID) {
        owners[date] = owner
    }

    func stage(_ text: String, on date: Date, owner: UUID, planner: PlannerModel) {
        guard editing(date, owner: owner), self.text(date, planner: planner) != text else { return }
        jobs.removeValue(forKey: date)?.cancel()
        pending[date] = Draft(text: text)
        jobs[date] = Task { [weak self, weak planner] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, let planner, !Task.isCancelled else { return }
            self.commit(date, planner: planner)
        }
    }

    func finish(_ date: Date, owner: UUID, planner: PlannerModel) {
        guard editing(date, owner: owner) else { return }
        owners[date] = nil
        commit(date, planner: planner)
    }

    func commit(_ date: Date, planner: PlannerModel) {
        jobs.removeValue(forKey: date)?.cancel()
        guard let draft = pending[date] else { return }
        if let issue = planner.saveNote(draft.text, on: date) {
            pending[date]?.error = issue
        } else { pending[date] = nil }
    }

    func flush(_ planner: PlannerModel) {
        owners.removeAll()
        for day in Array(pending.keys) { commit(day, planner: planner) }
    }

    func switchMode(_ planner: PlannerModel) {
        flush(planner)
        if planner.isDemo {
            pending = realFailures
            realFailures.removeAll()
        } else {
            realFailures = pending
            pending.removeAll()
        }
    }
}

struct PlannerNote: View {
    @ObservedObject var planner: PlannerModel
    @ObservedObject var drafts: PlanDrafts
    @ObservedObject var state: DeckState
    let date: Date
    let demo: Bool
    @State private var owner = UUID()
    @FocusState private var focused: Bool

    private var editing: Bool { drafts.editing(date, owner: owner) }
    private var content: String { drafts.text(date, planner: planner) }

    var body: some View {
        VStack(spacing: 9) {
            if editing {
                TextEditor(text: Binding(get: { content }, set: { value in
                    guard demo == planner.isDemo else { return }
                    drafts.stage(value, on: date, owner: owner, planner: planner)
                }))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .font(.system(size: 13)).foregroundStyle(.white)
                .padding(7).focused($focused)
                .background(Ink.backdrop.opacity(0.48), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Ink.mint.opacity(0.72) : Ink.rule))
                .accessibilityLabel("当日便签")
                .task {
                    await Task.yield()
                    if !Task.isCancelled && state.wantsKeyboard && editing { focused = true }
                }
            } else {
                Button { startEditing() } label: {
                    Text(verbatim: content.isEmpty ? "写下这一天的想法与备忘…" : content)
                        .foregroundStyle(content.isEmpty ? Ink.muted : .white)
                        .font(.system(size: 13)).multilineTextAlignment(.leading)
                        .lineSpacing(5).lineLimit(8).padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Ink.backdrop.opacity(0.38), in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }
                .buttonStyle(DeckButtonStyle()).help("编辑这一天的便签  ⌘F")
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel("编辑这一天的便签")
            }
            HStack(spacing: 5) {
                if let error = drafts.failure(date) {
                    Text("未保存 · " + error).foregroundStyle(Ink.amber).lineLimit(1).help(error)
                    Spacer(minLength: 1)
                    GlyphButton(icon: "arrow.clockwise", title: "重试保存") { drafts.commit(date, planner: planner) }
                } else {
                    Text(drafts.hasChanges(date) ? "等待保存" : demo ? "仅保存在演示中" : "自动保存到本机")
                    Text("·  \(content.count) 字").monospacedDigit()
                    Spacer(minLength: 2)
                }
                TransferButton(title: editing ? "完成" : "编辑便签", icon: editing ? "checkmark" : "pencil",
                               tint: Ink.mint) { if editing { finish() } else { startEditing() } }
            }.font(.system(size: 11)).foregroundStyle(Ink.muted).frame(height: 28)
        }
        .frame(height: 222)
        .onChange(of: state.wantsKeyboard) { _, wants in if !wants { finish() } }
        .onChange(of: focused) { was, active in if was && !active { finish() } }
        .onDisappear { finish() }
    }

    private func startEditing() {
        guard demo == planner.isDemo else { return }
        state.forInteraction()
        drafts.begin(date, owner: owner)
    }

    private func finish() {
        guard demo == planner.isDemo else { return }
        focused = false
        drafts.finish(date, owner: owner, planner: planner)
    }
}
