import SwiftUI

struct TokenValue: View {
    let count: Int?
    var size: CGFloat = 17

    private var display: String {
        guard let count else { return "—" }
        if count >= 1_000_000_000_000_000 {
            return String(format: "%.3g", Double(count))
        }
        return count.formatted(.number.notation(.compactName).locale(Locale(identifier: "en_US")))
    }

    var body: some View {
        Text(display)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(count == nil ? Ink.muted : Color.white)
            .accessibilityLabel(count?.formatted() ?? "未提供")
            .help(count?.formatted() ?? "工具未提供完整数据")
    }
}

struct TokenTrend: View {
    let week: TokenWeek
    let message: String?
    var wide = false
    private var plotHeight: CGFloat { wide ? 64 : 25 }
    @State private var hovered: Int?
    @State private var selected: Int?
    @FocusState private var focused: Int?
    @Environment(\.colorSchemeContrast) private var contrast

    private var highlighted: Int? { hovered ?? selected ?? focused }

    var body: some View {
        VStack(spacing: wide ? 9 : 4) {
            HStack(spacing: 4) {
                Text("今日 Token")
                TokenValue(count: week.today)
                Spacer(minLength: 1)
                Text("近 7 日合计")
                TokenValue(count: week.total)
            }
            .lineLimit(1)
            .frame(height: 22)
            if week.missing == 7 {
                Text(message ?? "暂无每日 Token 记录")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .multilineTextAlignment(.center).lineLimit(2)
            } else {
                let peak = max(1, week.days.compactMap(\.count).max() ?? 1)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(week.days.indices, id: \.self) { index in
                        let day = week.days[index]
                        Button { selected = selected == index ? nil : index } label: {
                            column(day, index: index, peak: peak)
                        }
                        .buttonStyle(.plain)
                        .focused($focused, equals: index)
                        .onHover { over in
                            if over { hovered = index }
                            else if hovered == index { hovered = nil }
                        }
                        .accessibilityLabel(description(day))
                        .accessibilityAddTraits(selected == index ? .isSelected : [])
                        .help(description(day))
                    }
                }
                Text(caption).lineLimit(1).minimumScaleFactor(0.78)
                    .frame(height: 14)
                    .foregroundStyle(highlighted != nil ? .white : Ink.muted)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(Ink.muted)
        .onChange(of: week.days.first?.date) { _, _ in selected = nil }
    }

    private func column(_ day: TokenWeek.Day, index: Int, peak: Int) -> some View {
        let active = highlighted == index
        let strong = index == 6 || active || contrast == .increased
        return VStack(spacing: 1) {
            ZStack(alignment: .bottom) {
                if let count = day.count, count > 0 {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Ink.mint.opacity(strong ? 1 : 0.62))
                        .frame(width: wide ? 22 : 21, height: max(3, plotHeight * Double(count) / Double(peak)))
                } else {
                    Text(day.count == nil ? "—" : "0")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(day.count == nil ? Ink.muted : Ink.mint)
                }
            }.frame(height: plotHeight, alignment: .bottom)
            Text(index == 6 ? "今" : String(Calendar.current.component(.day, from: day.date)))
                .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(strong ? .white : Ink.muted)
        }
        .frame(maxWidth: .infinity)
        .background(Ink.mint.opacity(active ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private func description(_ day: TokenWeek.Day) -> String {
        let date = day.date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
        return date + " · " + (day.count.map { $0.formatted() + " Token" } ?? "未上报")
    }

    private var caption: String {
        if let highlighted { return description(week.days[highlighted]) }
        if week.missing > 0 { return "缺 \(week.missing) 天，暂不合计 · 横线表示未上报" }
        if week.total == nil { return "合计不可用 · 选择柱形查看每日用量" }
        return "选择柱形查看每日用量"
    }
}
