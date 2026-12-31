import SwiftUI

/// A passive preview is a button, so displaying the panel can never focus an editor.
struct InboxSearch: View {
    @ObservedObject var state: DeckState
    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
            if editing {
                TextField("搜索标题或内容", text: $state.inboxFilter.query)
                    .textFieldStyle(.plain).autocorrectionDisabled().focused($focused)
                    .task {
                        await Task.yield()
                        if !Task.isCancelled, state.wantsKeyboard { focused = true }
                    }
            } else {
                Button(action: begin) {
                    HStack(spacing: 3) {
                        let query = state.inboxFilter.query
                        Text(verbatim: query.isEmpty ? "搜索通知" : query)
                            .foregroundStyle(query.isEmpty ? Ink.muted : .white).lineLimit(1)
                        Spacer(minLength: 0)
                        if !state.inboxFilter.active { Text("⌘F").foregroundStyle(Ink.muted) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel("搜索通知")
            }
            if editing || state.inboxFilter != InboxFilter() {
                GlyphButton(icon: "xmark.circle.fill", title: "清空搜索并重置所有筛选") {
                    state.inboxFilter = InboxFilter()
                    state.onCancelSearch?()
                }
            }
        }
        .padding(.leading, 9).padding(.trailing, 5)
        .frame(width: 184, height: 29)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Ink.mint : Ink.rule).allowsHitTesting(false))
        .padding(.leading, 8)
        .onChange(of: state.pinned) { _, pinned in if !pinned { state.onCancelSearch?() } }
        .onChange(of: state.expanded) { _, expanded in if !expanded { reset() } }
        .onDisappear { reset() }
    }

    private func begin() {
        let temporaryPin = !state.pinned
        state.forInteraction()
        editing = true
        state.onCancelSearch = { [weak state, editing = $editing, focused = $focused] in
            guard let state else { return }
            state.onCancelSearch = nil
            focused.wrappedValue = false
            editing.wrappedValue = false
            state.inboxFilter.query = ""
            if temporaryPin && state.pinned && state.page == .notifications { state.pinned = false }
        }
    }

    private func reset() {
        state.onCancelSearch?()
        if state.inboxFilter != InboxFilter() { state.inboxFilter = InboxFilter() }
    }
}
