import AppKit
import UniformTypeIdentifiers

@MainActor
enum AgentEditor {
    static func manual(model: DashboardModel, state: DeckState, original: CustomUsageAgent? = nil) {
        let percent = original?.remainingPercent.map { $0.rounded() == $0 ? String(Int($0)) : String($0) }
        form(model, state, original, name: original?.name ?? "", percent: percent ?? "", file: nil)
    }

    static func edit(_ agent: CustomUsageAgent, model: DashboardModel, state: DeckState) {
        if let file = agent.fileURL {
            form(model, state, agent, name: agent.name, percent: "", file: file)
        } else {
            manual(model: model, state: state, original: agent)
        }
    }

    static func chooseFile(model: DashboardModel, state: DeckState,
                           original: CustomUsageAgent? = nil, name: String = "") {
        guard !model.isDemo else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.message = "选择本地额度文件。MacDeck 每分钟读取一次，不修改原件。"
        state.present(picker) { response in
            guard response == .OK, let url = picker.url, !model.isDemo else { return }
            let proposed = String(url.deletingPathExtension().lastPathComponent.prefix(24))
            DispatchQueue.main.async {
                form(model, state, original, name: name.isEmpty ? proposed : name, percent: "", file: url)
            }
        }
    }

    static func remove(_ agent: UsageAgent, model: DashboardModel, state: DeckState) {
        guard !model.isDemo else { return }
        let alert = NSAlert()
        alert.messageText = "移除「\(agent.name)」？"
        switch agent {
        case .builtin:
            alert.informativeText = "停止接收该项额度并移除卡片，保留会话设置与已安装的钩子。"
        case .custom:
            alert.informativeText = "将删除此智能体的本机设置，不会修改或删除原文件。"
        }
        alert.addButton(withTitle: "移除").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        state.present(alert) { response in
            guard response == .alertFirstButtonReturn, !model.isDemo else { return }
            model.removeAgent(agent)
        }
    }

    static func add(_ provider: AIProvider, model: DashboardModel, state: DeckState) {
        guard !model.isDemo else { return }
        let agent = UsageAgent.builtin(provider)
        model.addBuiltin(provider)
        didSave(agent, model, state)
    }

    private static func didSave(_ agent: UsageAgent, _ model: DashboardModel, _ state: DeckState) {
        let all = model.usageAgents
        guard let index = all.firstIndex(where: { $0.id == agent.id }) else { return }
        state.addingAgent = false
        state.selectUsageSettingsPage(index / 3, count: AgentPages(all, index: 0, size: 3).count)
        state.selectUsagePage(index / 2, count: AgentPages(all, index: 0).count)
    }

    static func parsePercent(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ".").replacingOccurrences(of: ",", with: ".")
        let digits = cleaned.hasSuffix("%") || cleaned.hasSuffix("％") ? String(cleaned.dropLast()) : cleaned
        return Double(digits.trimmingCharacters(in: .whitespaces))
    }

    private static func form(_ model: DashboardModel, _ state: DeckState, _ original: CustomUsageAgent?,
                             name: String, percent: String, file: URL?, problem: String? = nil) {
        guard !model.isDemo else { return }
        let sheet = NSAlert()
        sheet.messageText = original == nil ? "添加智能体" : "编辑智能体"
        sheet.informativeText = problem ?? (file == nil
            ? "请输入名称和 0 至 100 之间的剩余百分比，之后可随时调整。"
            : "仅关联此 JSON 文件，每分钟刷新一次。文件需包含 remainingPercent。")
        if problem != nil { sheet.alertStyle = .warning }
        sheet.addButton(withTitle: original == nil ? "添加" : "保存")
        sheet.addButton(withTitle: "取消")
        if file != nil { sheet.addButton(withTitle: "更换文件…") }
        let pane = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 86))
        func row(_ title: String, _ value: String, _ key: String, _ y: CGFloat) -> NSTextField {
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: 0, y: y + 3, width: 78, height: 21)
            pane.addSubview(label)
            let field = NSTextField(string: value)
            field.frame = NSRect(x: 82, y: y, width: 218, height: 26)
            field.identifier = NSUserInterfaceItemIdentifier(key)
            field.setAccessibilityLabel(title)
            field.cell?.usesSingleLineMode = true
            field.cell?.isScrollable = true
            pane.addSubview(field)
            return field
        }
        let label = row("名称", name, "agent-name", 49)
        label.placeholderString = "1–24 个字符"
        let number: NSTextField?
        if let file {
            number = nil
            let path = NSTextField(labelWithString: file.lastPathComponent)
            path.frame = NSRect(x: 0, y: 12, width: 300, height: 22)
            path.lineBreakMode = .byTruncatingMiddle
            path.toolTip = file.path
            pane.addSubview(path)
        } else {
            let field = row("剩余额度 %", percent, "agent-percent", 10)
            field.placeholderString = "例如 75"
            label.nextKeyView = field
            number = field
        }
        sheet.accessoryView = pane
        sheet.window.initialFirstResponder = label
        state.present(sheet) { response in
            guard !model.isDemo else { return }
            let name = label.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if response == .alertThirdButtonReturn, file != nil {
                DispatchQueue.main.async { chooseFile(model: model, state: state, original: original, name: name) }
                return
            }
            guard response == .alertFirstButtonReturn else { return }
            let amount = number?.stringValue ?? ""
            let entry = CustomUsageAgent(id: original?.id ?? UUID(), name: name, fileURL: file,
                                         remainingPercent: number == nil ? nil : parsePercent(amount))
            if let error = model.saveCustom(entry, replacing: original) {
                DispatchQueue.main.async {
                    form(model, state, original, name: name, percent: amount, file: file, problem: error)
                }
            } else {
                didSave(.custom(entry), model, state)
            }
        }
    }
}
