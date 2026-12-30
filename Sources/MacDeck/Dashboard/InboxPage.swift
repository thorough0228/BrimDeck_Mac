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
    @State private var unreadOnly = false
    @State private var page = 0
    @State private var timerPage = 0

    var body: some View {
        let items = unreadOnly ? inbox.items.filter { !$0.isRead } : inbox.items
        let last = max(0, items.count - 1) / 4
        return HStack(spacing: 12) {
            VStack(spacing: 4) {
                HStack(spacing: 2) {
                    filter("全部", false, inbox.items.count)
                    filter("未读", true, inbox.unreadCount)
                    Spacer(minLength: 0)
                    GlyphButton(icon: "checkmark.circle", title: "全部标为已读") { inbox.markAllRead() }
                        .disabled(inbox.unreadCount == 0)
                    GlyphButton(icon: "trash", title: "清除已读通知") { inbox.clearRead() }
                        .disabled(!inbox.items.contains(where: \.isRead))
                    PageStepper(page: $page, last: last)
                }.frame(height: 28)
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bell").font(.system(size: 24)).foregroundStyle(Ink.blue)
                        Text(unreadOnly ? "没有未读通知" : "暂无通知").font(.system(size: 14, weight: .semibold))
                        Text("会话变化、日程和计时提醒会显示在这里。")
                            .foregroundStyle(Ink.muted).font(.system(size: 11.5))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        ForEach(items.dropFirst(min(last, page) * 4).prefix(4)) { item in
                            row(item)
                        }
                    }.frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(10).frame(width: 330, height: 236).card(tint: Ink.blue)
            .onChange(of: last) { _, n in page = min(page, n) }
            reminders
        }
    }

    private func filter(_ title: String, _ unread: Bool, _ count: Int) -> some View {
        let selected = unreadOnly == unread
        return Button { unreadOnly = unread; page = 0 } label: {
            Text("\(title) \(count)").monospacedDigit().font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 7).frame(height: 28).lineLimit(1)
        }.buttonStyle(DeckButtonStyle(tint: selected ? Ink.blue : .white, active: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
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
            if let date = item.planDate {
                GlyphButton(icon: "calendar", title: "标为已读并查看日程") {
                    inbox.markRead(item.id)
                    openPlan(date)
                }
            } else if item.isSession {
                GlyphButton(icon: "arrow.up.right", title: "标为已读并查看会话") {
                    inbox.markRead(item.id)
                    state.page = .sessions
                }
            }
            GlyphButton(icon: "xmark", title: "移除此通知") { inbox.remove(item.id) }
        }.frame(height: 46)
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
            Text(inbox.isDemo ? "仅模拟计时，不发送通知" : "应用运行时即可提醒，无需授权")
                .font(.system(size: 11)).foregroundStyle(Ink.muted).lineLimit(1)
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
