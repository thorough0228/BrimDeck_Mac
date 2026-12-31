import SwiftUI

struct InboxSnooze: View {
    @ObservedObject var inbox: InboxModel
    let item: InboxItem
    let close: (Int?) -> Void
    @State private var rejected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("稍后提醒", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                GlyphButton(icon: "xmark", title: "返回快速提醒") { close(nil) }
            }
            Text(verbatim: item.title).fontWeight(.medium).lineLimit(1).help(item.title)
            Text("本次运行内仅在站内再次提醒。")
                .foregroundStyle(Ink.muted).font(.system(size: 11.5))
            Spacer(minLength: 0)
            TimelineView(.periodic(from: Date(), by: 1)) { _ in
                let reason = inbox.snoozeUnavailableReason(item.id)
                VStack(alignment: .leading, spacing: 10) {
                    Grid(horizontalSpacing: 8, verticalSpacing: 6) {
                        ForEach([0, 2], id: \.self) { offset in
                            GridRow {
                                ForEach(InboxModel.snoozeChoices.dropFirst(offset).prefix(2), id: \.self) { minutes in
                                    option(minutes)
                                }
                            }
                        }
                    }
                    Text(reason ?? (rejected ? "此时长已不可用，请重新选择。" : "提醒时间须早于本次日程结束和下次重复提醒。"))
                        .font(.system(size: 11.5)).foregroundStyle(reason != nil || rejected ? Ink.amber : Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(height: 34, alignment: .topLeading)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(width: 226, height: 236).card(tint: Ink.mint)
    }

    private func option(_ minutes: Int) -> some View {
        let available = inbox.canSnooze(item.id, minutes: minutes)
        return Button {
            if inbox.snooze(item.id, minutes: minutes) { close(minutes) }
            else { rejected = true }
        } label: {
            Text("\(minutes) 分钟后").font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity).frame(height: 31)
        }
        .buttonStyle(DeckButtonStyle(tint: Ink.mint, active: available))
        .disabled(!available)
        .help(available ? "延后 \(minutes) 分钟" : "该时间已达或超过日程结束、下次重复提醒时间")
    }
}
