import Foundation
import Darwin

/// Setup runs only as an explicit Terminal action. It neither starts apps nor grants hook trust.
enum IntegrationSetup {
    private enum ErrorCase: Error { case unsafePath, notJSON, changed }

    private static var executable: String {
        Bundle.main.executableURL?.path ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardized.path
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func terminalCommand(_ provider: AIProvider, remove: Bool) -> String {
        quoted(executable) + (remove ? " --macdeck-remove " : " --macdeck-setup ") + provider.rawValue
    }

    private static func location(_ provider: AIProvider) throws -> URL {
        let codex = provider == .codex
        let env = ProcessInfo.processInfo.environment[codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"]
        let base: URL
        if let env, !env.isEmpty {
            guard env.hasPrefix("/") else { throw ErrorCase.unsafePath }
            base = URL(fileURLWithPath: env, isDirectory: true)
        } else {
            base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(codex ? ".codex" : ".claude")
        }
        return base.appendingPathComponent(codex ? "hooks.json" : "settings.json")
    }

    static func run(_ provider: AIProvider, remove: Bool) {
        do {
            let file = try location(provider)
            guard isatty(STDIN_FILENO) != 0 else {
                print("请在交互式终端中执行，未写入配置。")
                return
            }
            try update(file: file, provider: provider, remove: remove) { existing in
                print("MacDeck · \(remove ? "移除" : "接入") \(provider.title)")
                print("文件  \(file.path)")
                print("程序  \(executable)")
                print("事件  \(events(provider).joined(separator: " / "))")
                print("仅合并或移除本应用的钩子。会话只发送本地代号、来源、状态和时间，不作授权决定。")
                if provider == .claude {
                    print(remove ? "恢复原 statusLine 命令。" : "通过 statusLine 转发额度和上下文计数，保留原命令及输出。")
                }
                print(existing ? "旧文件将先以仅本人可读写的权限备份到同目录。配置将按标准 JSON 重新排版。" : "将创建缺少的配置文件。")
                print("输入 yes 确认，其余输入取消。")
                return readLine() == "yes"
            }
        } catch ErrorCase.changed {
            print("配置文件已发生变化，本次未覆盖。请重新运行。")
        } catch ErrorCase.notJSON {
            print("现有配置格式不受支持，或已修改 MacDeck 的条目。本次未覆盖，请先检查。")
        } catch {
            print("无法安全更新配置，请检查文件所属用户、符号链接及目录权限。")
        }
    }

    private static func events(_ provider: AIProvider) -> [String] {
        let common = ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "SessionEnd", "Interrupt"]
        return provider == .codex ? common : common + ["StopFailure", "PostToolUseFailure", "Notification"]
    }

    private static func readExisting(_ file: URL) throws -> Data? {
        var info = stat()
        if lstat(file.path, &info) != 0 {
            guard errno == ENOENT else { throw ErrorCase.unsafePath }
            return nil
        }
        guard info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFREG, info.st_size < 8 * 1024 * 1024
        else { throw ErrorCase.unsafePath }
        return try Data(contentsOf: file)
    }

    static func update(file: URL, provider: AIProvider, remove: Bool,
                       confirm: (Bool) -> Bool, report: (String) -> Void = { print($0) }) throws {
        let before = try readExisting(file)
        guard let root = try? JSONSerialization.jsonObject(with: before ?? Data("{}".utf8)) as? DeckJSON
        else { throw ErrorCase.notJSON }
        let revised = try edit(root, provider: provider, remove: remove, executable: executable)
        guard !(root as NSDictionary).isEqual(to: revised) else {
            report("当前配置无需更改。")
            return
        }
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let bytes = try JSONSerialization.data(withJSONObject: revised, options: options) + Data([10])
        guard confirm(before != nil) else { report("已取消。"); return }
        let dir = file.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        var info = stat()
        guard lstat(dir.path, &info) == 0, info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o022) == 0
        else { throw ErrorCase.unsafePath }
        // This is a dedicated short-lived terminal invocation. Restrict temporary files and backups.
        let mask = umask(0o077)
        defer { umask(mask) }
        guard try readExisting(file) == before else { throw ErrorCase.changed }
        if let before {
            let backup = file.appendingPathExtension("macdeck-\(UUID().uuidString).bak")
            try before.write(to: backup, options: .withoutOverwriting)
            report("原文件备份  \(backup.path)")
        }
        guard try readExisting(file) == before else { throw ErrorCase.changed }
        try bytes.write(to: file, options: .atomic)
        report(remove ? "已移除 MacDeck 集成，请重启对应工具。" : "已写入。请重启对应工具并审阅新增的钩子。")
        if !remove && provider == .codex { report("在 Codex 中通过 /hooks 或“设置 → 钩子”审阅并信任后生效。") }
    }

    static func edit(_ original: DeckJSON, provider: AIProvider, remove: Bool, executable: String) throws -> DeckJSON {
        var root = original
        var hooks = try dictionary(root["hooks"])
        let binary = quoted(executable)
        let command = binary + " --macdeck-hook " + provider.rawValue
        for name in events(provider) {
            if hooks[name] != nil && !(hooks[name] is [DeckJSON]) { throw ErrorCase.notJSON }
            var groups = hooks[name] as? [DeckJSON] ?? []
            let initial = groups.count
            // Only a single, unchanged MacDeck handler is eligible for removal.
            groups.removeAll { group in
                guard group.count == 1, let actions = group["hooks"] as? [DeckJSON], actions.count == 1,
                      actions[0].count == 3, actions[0]["type"] as? String == "command",
                      actions[0]["timeout"] as? Int == 3, let item = actions[0]["command"] as? String else { return false }
                return item == command
            }
            // If the application moved or an entry was customized, never duplicate or silently
            // drop the old registration. Let the user inspect it before proceeding.
            for group in groups {
                let actions = group["hooks"] as? [DeckJSON] ?? []
                if actions.contains(where: { ($0["command"] as? String)?.contains("--macdeck-hook ") == true }) {
                    throw ErrorCase.notJSON
                }
            }
            if !remove {
                groups.append(["hooks": [["type": "command", "command": command, "timeout": 3]]])
            }
            if !groups.isEmpty { hooks[name] = groups }
            else if initial > 0 { hooks[name] = nil }
        }
        if !hooks.isEmpty { root["hooks"] = hooks }
        else if let old = original["hooks"] as? DeckJSON, !old.isEmpty { root["hooks"] = nil }
        if provider == .claude {
            let direct = binary + " --macdeck-status"
            let prefix = "if [ -x " + binary + " ]; then " + binary + " --macdeck-status-pipe; else /bin/cat; fi | (\n"
            let suffix = "\n)"
            if root["statusLine"] != nil {
                var line = try dictionary(root["statusLine"])
                guard line["type"] as? String == "command", let existing = line["command"] as? String
                else { throw ErrorCase.notJSON }
                if existing == direct {
                    if remove {
                        guard line.count == 2 else { throw ErrorCase.notJSON }
                        root["statusLine"] = nil
                    }
                } else if existing.hasPrefix(prefix), existing.hasSuffix(suffix) {
                    if remove {
                        line["command"] = String(existing.dropFirst(prefix.count).dropLast(suffix.count))
                        root["statusLine"] = line
                    }
                } else if existing.contains("--macdeck-status") {
                    throw ErrorCase.notJSON
                } else if !remove {
                    line["command"] = prefix + existing + suffix
                    root["statusLine"] = line
                }
            } else if !remove {
                root["statusLine"] = ["type": "command", "command": direct]
            }
        }
        return root
    }

    private static func dictionary(_ value: Any?) throws -> DeckJSON {
        if value == nil { return [:] }
        guard let dictionary = value as? DeckJSON else { throw ErrorCase.notJSON }
        return dictionary
    }
}
