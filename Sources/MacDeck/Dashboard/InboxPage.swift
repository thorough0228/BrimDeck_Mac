import SwiftUI

struct BannerControl: View {
    @ObservedObject var inbox: InboxModel
    @ObservedObject var state: DeckState
    var body: some View {
        Text("计时提醒").font(.system(size: 11.5)).foregroundStyle(Ink.muted)
        TransferButton(title: inbox.isLoading ? "请求中…" : inbox.systemEnabled ? "关闭系统横幅" : "开启系统横幅",
                       icon: inbox.systemEnabled ? "bell.badge.fill" : "bell.badge",
                       tint: inbox.systemEnabled ? Ink.mint : nil) {
            if inbox.systemEnabled { inbox.disableSystem() }
            else {
                if !inbox.isDemo { state.pinned = true }
                inbox.enableSystem()
            }
        }.disabled(inbox.isLoading)
            .help(inbox.isDemo ? "模拟开关，不申请权限或发送通知" : "只用于计时提醒，不读取其他应用通知")
    }
}

struct InboxStatus: View {
    @ObservedObject var inbox: InboxModel
    var body: some View {
        let fallback = inbox.isDemo ? "模拟通知，不发送系统横幅" : "仅收录会话变化、日程提醒和计时提醒"
        let text = inbox.status.isEmpty ? fallback : inbox.status
        Label(text, systemImage: inbox.systemEnabled ? "bell.badge" : "info.circle")
            .lineLimit(1).minimumScaleFactor(0.85).help(text)
    }
}

struct InboxPage: View {
    @ObservedObject var inbox: InboxModel
    @ObservedObject var state: DeckState
    @State private var page = 0
    @State private var timerPage = 0
    @State private var feedback: String?

    var body: some View {
        let result = InboxResults(items: inbox.items, filter: state.inboxFilter)
        let visible = result.page(page)
        return HStack(spacing: 12) {
            VStack(spacing: 0) {
                filters(result.rows.count)
                if result.rows.isEmpty {
                    empty
                } else {
                    VStack(spacing: 0) {
                        ForEach(visible) { item in row(item) }
                    }.frame(maxHeight: .infinity, alignment: .top)
                }
                batchActions(result)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(width: 330, height: 236).card(tint: Ink.blue)
            if let item = visible.first(where: { $0.id == state.snoozeID && $0.planDate != nil }) {
                InboxSnooze(inbox: inbox, item: item) { minutes in
                    state.snoozeID = nil
                    if let minutes { feedback = "将在 \(minutes) 分钟后再次提醒" }
                }
            } else {
                reminders
            }
        }
        .onChange(of: state.inboxFilter) { _, _ in page = 0; state.snoozeID = nil }
        .onChange(of: result.last) { _, n in page = min(page, n) }
        .onChange(of: visible.map(\.id)) { _, ids in
            if let selected = state.snoozeID, !ids.contains(selected) { state.snoozeID = nil }
        }
        .onDisappear { state.snoozeID = nil }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            feedback = nil
        }
    }

    private func filters(_ count: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(InboxFilter.Kind.allCases, id: \.self) { kind in
                let chosen = state.inboxFilter.kind == kind
                Button { state.inboxFilter.kind = kind } label: {
                    Text(kind.rawValue).frame(width: 41, height: 26)
                }.buttonStyle(DeckButtonStyle(tint: Ink.blue, active: chosen))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
            }
            Rectangle().fill(Ink.rule).frame(width: 1, height: 14).padding(.horizontal, 5)
            let unread = state.inboxFilter.unreadOnly
            Button { state.inboxFilter.unreadOnly.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: unread ? "checkmark.circle.fill" : "circle")
                    Text("未读")
                }.frame(width: 56, height: 26)
            }.buttonStyle(DeckButtonStyle(tint: Ink.amber, active: unread))
                .accessibilityLabel("仅看未读").accessibilityAddTraits(unread ? .isSelected : [])
            Spacer(minLength: 0)
            Text("\(count) 条").foregroundStyle(Ink.muted).monospacedDigit().padding(.trailing, 5)
        }
        .font(.system(size: 11.5, weight: .medium))
        .frame(height: 30)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: state.inboxFilter.active ? "magnifyingglass" : "bell")
                .font(.system(size: 21)).foregroundStyle(Ink.blue)
            Text(state.inboxFilter.active ? "没有匹配的通知" : "暂无通知")
                .font(.system(size: 13, weight: .semibold))
            if state.inboxFilter.active {
                TransferButton(title: "重置筛选", icon: "arrow.counterclockwise", tint: Ink.blue) {
                    state.inboxFilter = InboxFilter()
                    state.onCancelSearch?()
                }
            } else {
                Text("会话变化、日程和计时提醒会显示在这里。")
                    .foregroundStyle(Ink.muted).font(.system(size: 11.5))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func batchActions(_ result: InboxResults) -> some View {
        let mark = "将\(result.scope)中的 \(result.unread.count) 条未读通知标为已读"
        let clear = "清除\(result.scope)中的 \(result.read.count) 条已读通知"
        return HStack(spacing: 3) {
            Text(result.scope).foregroundStyle(Ink.muted).padding(.leading, 4)
            Button { inbox.markRead(result.unread) } label: {
                actionText("标已读", count: result.unread.count, symbol: "checkmark.circle")
            }.buttonStyle(DeckButtonStyle(tint: Ink.mint))
                .accessibilityLabel(mark).help(mark).disabled(result.unread.isEmpty)
            Button { requestClear(result) } label: {
                actionText("清除", count: result.read.count, symbol: "trash")
            }.buttonStyle(DeckButtonStyle(tint: Ink.red))
                .accessibilityLabel(clear).help(clear).disabled(result.read.isEmpty)
            Spacer(minLength: 0)
            PageStepper(page: $page, last: result.last)
        }
        .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.88)
        .frame(height: 30)
        .overlay(alignment: .top) { Rectangle().fill(Ink.rule).frame(height: 0.75) }
    }

    private func actionText(_ text: String, count: Int, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text("\(text) \(count)").monospacedDigit()
        }.padding(.horizontal, 5).frame(height: 26)
    }

    private func requestClear(_ result: InboxResults) {
        guard !result.read.isEmpty else { return }
        let alert = NSAlert()
        let mode = inbox.isDemo
        alert.messageText = "清除\(result.scope)中的 \(result.read.count) 条已读通知？"
        alert.informativeText = result.last > 0 ? "操作包含所有匹配页。未读通知和新到通知会保留。" : "未读通知和其他通知会保留。"
        alert.addButton(withTitle: "清除已读").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        state.present(alert) { response in
            guard response == .alertFirstButtonReturn, inbox.isDemo == mode else { return }
            inbox.remove(result.clearable(in: inbox.items))
        }
    }

    private func row(_ item: InboxItem) -> some View {
        HStack(spacing: 2) {
            Button {
                inbox.markRead(item.id)
                if let date = item.planDate { openPlan(date) }
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(item.isRead ? Ink.rule : Ink.amber).frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.title).font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(item.isRead ? Ink.muted : .white)
                        Text(verbatim: item.detail).font(.system(size: 11)).foregroundStyle(Ink.muted)
                    }.lineLimit(1)
                    Spacer(minLength: 1)
                    Text(DeckClock.stamp(item.date, now: Date())).monospacedDigit()
                        .font(.system(size: 11)).foregroundStyle(Ink.muted).fixedSize()
                }.padding(.horizontal, 6).frame(height: 40)
            }
            .buttonStyle(DeckButtonStyle(tint: Ink.blue))
            .accessibilityLabel((item.isRead ? "已读，" : "未读，") + item.title + "，" + item.detail)
            .help(item.planDate != nil ? "查看这一天的日程" : item.isRead ? "已读" : "标为已读")
            if item.planDate != nil {
                Button { state.snoozeID = state.snoozeID == item.id ? nil : item.id } label: {
                    Label("稍后", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, 5).frame(height: 26)
                }
                .fixedSize()
                .buttonStyle(DeckButtonStyle(tint: Ink.mint, active: state.snoozeID == item.id))
                .accessibilityLabel("稍后提醒").help(inbox.snoozeUnavailableReason(item.id) ?? "稍后重新提醒此日程")
            } else if item.isSession {
                GlyphButton(icon: "arrow.up.right", title: "标为已读并查看会话") {
                    inbox.markRead(item.id)
                    state.page = .sessions
                }
            }
            GlyphButton(icon: "xmark", title: "移除此通知") { inbox.remove(item.id) }
        }.frame(height: 40)
            .overlay(alignment: .top) { Rectangle().fill(Ink.rule).frame(height: 0.75) }
    }

    private func openPlan(_ date: Date) {
        state.plannerDate = AgendaDisplay.calendar.startOfDay(for: date)
        SettingsRoute.planner(.events).open(state)
    }

    private var reminders: some View {
        let last = max(0, inbox.pending.count - 1) / 3
        return VStack(alignment: .leading, spacing: 6) {
            Label("快速提醒", systemImage: "timer").font(.system(size: 13.5, weight: .semibold))
            Text(feedback ?? (inbox.isDemo ? "仅模拟计时，不发送通知" : "应用运行时即可提醒，无需授权"))
                .font(.system(size: 11)).foregroundStyle(feedback == nil ? Ink.muted : Ink.mint).lineLimit(1)
            HStack(spacing: 5) {
                ForEach([1, 5, 15], id: \.self) { minutes in
                    Button { inbox.remind(inMinutes: minutes); timerPage = 0 } label: {
                        Text("\(minutes) 分钟").font(.system(size: 11.5, weight: .medium))
                            .frame(maxWidth: .infinity).frame(height: 28)
                    }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
                        .accessibilityLabel("\(minutes) 分钟后提醒")
                }
            }
            Rectangle().fill(Ink.rule).frame(height: 1)
            HStack {
                Text("待发 \(inbox.pending.count)").font(.system(size: 12, weight: .medium))
                Spacer(minLength: 1)
                PageStepper(page: $timerPage, last: last)
            }.frame(height: 26)
            if inbox.pending.isEmpty {
                Text("暂无待发提醒").foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ReminderTimes(pending: Array(inbox.pending.dropFirst(min(last, timerPage) * 3).prefix(3)),
                              active: state.expanded && state.page == .notifications,
                              cancel: inbox.cancel)
            }
        }.padding(.horizontal, 14).padding(.vertical, 12)
        .frame(width: 226, height: 236).card(tint: Ink.mint)
        .onChange(of: last) { _, n in timerPage = min(timerPage, n) }
    }
}

private struct ReminderTimes: View {
    let pending: [PendingAlert]
    let active: Bool
    let cancel: (String) -> Void
    @State private var now = Date()

    var body: some View {
        VStack(spacing: 0) {
            ForEach(pending) { item in
                let seconds = Int(max(0, min(86400, ceil(item.date.timeIntervalSince(now)))))
                HStack(spacing: 4) {
                    Image(systemName: "clock").foregroundStyle(Ink.muted)
                    Text(DeckClock.time(item.date, seconds: true))
                    Spacer(minLength: 1)
                    Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 11.5)).foregroundStyle(Ink.mint)
                        .accessibilityLabel("剩余 \(seconds / 60) 分 \(seconds % 60) 秒")
                    GlyphButton(icon: "xmark.circle", title: "取消此提醒") { cancel(item.id) }
                }.monospacedDigit().frame(height: 28)
            }
        }.frame(maxHeight: .infinity, alignment: .top)
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                now = Date()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
}
