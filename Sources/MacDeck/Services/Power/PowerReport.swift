import CryptoKit
import Foundation

enum PowerReadError: Error {
    case unavailable, timeout, oversized, invalidReport
}

enum PowerReport: Equatable, Sendable {
    case bluetoothOff
    case connected([PowerDevice])

    private typealias Object = [String: Any]
    // Stable during this run, unlinkable across launches. The raw key is never a UI identifier.
    private static let salt = SymmetricKey(size: .bits256)

    static func parse(_ bytes: Data) throws -> PowerReport {
        guard bytes.count <= PowerProfiler.byteLimit else { throw PowerReadError.oversized }
        guard let root = try? JSONSerialization.jsonObject(with: bytes) as? Object,
              let adapters = root["SPBluetoothDataType"] as? [Object], !adapters.isEmpty
        else { throw PowerReadError.invalidReport }

        var devices: [PowerDevice] = []
        var seen = Set<String>()
        var anonymous: [String: Int] = [:]
        var offCount = 0
        var recognized = false
        for adapter in adapters {
            try Task.checkCancellation()
            let controller = adapter["controller_properties"] as? Object
            if flag(controller?["controller_powerState"] ?? controller?["controller_power_state"]) == false {
                offCount += 1
                continue
            }
            // Only these groups can establish connectivity. "device_not_connected"
            // may be the only group present, but never contributes device rows.
            if adapter["device_not_connected"] is [Any] || controller != nil { recognized = true }
            for group in ["device_connected", "connected_devices", "devices"] {
                guard let value = adapter[group] else { continue }
                let items: [Object]
                if let list = value as? [Object] { items = list }
                else if let map = value as? Object { items = [map] }
                else { throw PowerReadError.invalidReport }
                recognized = true
                for item in items {
                    try Task.checkCancellation()
                    let entries: [(String, Object)]
                    if let name = (item["device_name"] ?? item["_name"] ?? item["name"]) as? String {
                        entries = [(name, item)]
                    } else {
                        entries = item.keys.sorted().compactMap { name in
                            guard let info = item[name] as? Object else { return nil }
                            return (name, info)
                        }
                    }
                    for (rawName, info) in entries {
                        try Task.checkCancellation()
                        let markers = ["device_connected", "connected", "isConnected", "device_isConnected",
                                       "device_connectionState"].compactMap { info[$0] }
                        guard group != "devices" || !markers.isEmpty,
                              markers.allSatisfy({ flag($0) == true }) else { continue }
                        let properties = normalized(info)
                        let name = displayName(rawName, properties)
                        let identity = deviceKey(rawName, properties, occurrences: &anonymous)
                        guard seen.insert(identity).inserted else { continue }
                        let levels = levels(properties)
                        devices.append(PowerDevice(id: identity, name: name, symbol: symbol(name, properties), levels: levels))
                    }
                }
            }
        }
        if offCount == adapters.count { return .bluetoothOff }
        guard recognized else { throw PowerReadError.invalidReport }
        return .connected(devices)
    }

    private static func flag(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        guard let raw = value as? String else { return nil }
        switch raw.lowercased() {
        case "yes", "on", "true", "1", "connected", "attrib_on", "attrib_yes", "attrib_connected", "device_connected": return true
        case "no", "off", "false", "0", "disconnected", "attrib_off", "attrib_no", "attrib_disconnected": return false
        default: return nil
        }
    }

    private static func normalized(_ info: Object) -> Object {
        var properties = Object()
        for (key, value) in info {
            let lower = key.lowercased().filter { $0.isLetter || $0.isNumber }
            let field = lower.hasPrefix("device") ? String(lower.dropFirst(6)) : lower
            if properties[field] != nil { properties[field] = NSNull() }
            else { properties[field] = value }
        }
        return properties
    }

    private static func displayName(_ raw: String, _ info: Object) -> String {
        let name = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let clean = String(name).trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean == info["address"] as? String || clean == info["serialnumber"] as? String ||
            clean.range(of: #"^(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}$|^[0-9a-fA-F]{12}$"#, options: .regularExpression) != nil {
            return "蓝牙设备"
        }
        return String(clean.prefix(80))
    }

    private static func deviceKey(_ name: String, _ info: Object, occurrences: inout [String: Int]) -> String {
        let key: String
        if let address = info["address"] as? String, !address.isEmpty {
            key = "address/" + address.lowercased().replacingOccurrences(of: "-", with: ":")
        } else if let serial = info["serialnumber"] as? String, !serial.isEmpty {
            key = "serial/" + serial
        } else {
            let ordinal = occurrences[name, default: 0]
            occurrences[name] = ordinal + 1
            key = "anonymous/\(ordinal)/\(name)"
        }
        let code = HMAC<SHA256>.authenticationCode(for: Data(key.utf8), using: salt)
        return Data(code.prefix(16)).base64EncodedString()
    }

    private static func percent(_ value: Any) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            guard let exact = number as? Int, (0...100).contains(exact) else { return nil }
            return exact
        }
        guard let raw = value as? String else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.last == "%" || text.last == "％" {
            text.removeLast()
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard (1...3).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }),
              let exact = Int(text), exact <= 100 else { return nil }
        return exact
    }

    private static func levels(_ fields: Object) -> [PowerLevel] {
        func level(_ label: String, keys: [String]) -> PowerLevel? {
            let values = Set(keys.compactMap { fields[$0].flatMap(percent) })
            guard values.count == 1, let value = values.first else { return nil }
            return PowerLevel(label: label, percent: value)
        }
        var components = [
            level("左耳", keys: ["batterylevelleft", "leftbatterylevel", "batteryleft", "batterypercentleft", "batterylevelleftearbud"]),
            level("右耳", keys: ["batterylevelright", "rightbatterylevel", "batteryright", "batterypercentright", "batterylevelrightearbud"])
        ].compactMap { $0 }
        // A case can report zero independently of the headset. Never infer a missing ear.
        if components.isEmpty,
           let whole = level("电量", keys: ["batterylevel", "batterypercent", "batterypercentage",
                                           "batterylevelmain", "batterylevelcombined", "battery"]) {
            components.append(whole)
        }
        if let chargingCase = level("充电盒", keys: ["batterylevelcase", "casebatterylevel", "batterycase",
                                                   "batterypercentcase", "batterylevelchargingcase"]) {
            components.append(chargingCase)
        }
        return components
    }

    private static func symbol(_ name: String, _ fields: Object) -> String {
        let type = ["minortype", "majortype", "type"].compactMap { fields[$0] as? String }.joined(separator: " ")
        let text = (type + " " + name).lowercased()
        func has(_ words: String...) -> Bool { words.contains(where: text.contains) }
        if has("trackpad", "touchpad", "触控板") { return "trackpad" }
        if has("keyboard", "键盘") { return "keyboard" }
        if has("mouse", "鼠标") { return "computermouse" }
        if has("airpods pro") { return "airpodspro" }
        if has("airpods max") { return "airpodsmax" }
        if has("airpods") { return "airpods" }
        if has("headphone", "headset", "earbud", "耳机") { return "headphones" }
        if has("speaker", "音箱") { return "hifispeaker" }
        if has("gamepad", "controller", "手柄") { return "gamecontroller" }
        return "dot.radiowaves.left.and.right"
    }
}
