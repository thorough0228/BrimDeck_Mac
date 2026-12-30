import EventKit
import Foundation

/// Deliberately returns late results even after cancellation. No EventKit store is created.
@MainActor
private final class SyntheticSource: AgendaSource {
    var grants: [CheckedContinuation<Bool, Never>] = []
    var months: [DateInterval] = []
    var results: [Int: CheckedContinuation<[AgendaEvent], Error>] = [:]
    var cancelled = 0

    func authorize() async throws -> Bool {
        let granted = await withCheckedContinuation { grants.append($0) }
        if Task.isCancelled { cancelled += 1 }
        return granted
    }

    func read(_ month: DateInterval) async throws -> [AgendaEvent] {
        let number = months.count
        months.append(month)
        let rows: [AgendaEvent] = try await withCheckedThrowingContinuation { results[number] = $0 }
        if Task.isCancelled { cancelled += 1 }
        return AgendaEvent.ordered(rows, in: month)
    }

    func finish(_ number: Int) {
        let month = months[number]
        let end = month.start.addingTimeInterval(90 * 60)
        let row = AgendaEvent(id: String(number), title: "合成", start: month.start.addingTimeInterval(-1),
                              end: end, allDay: false)
        results.removeValue(forKey: number)!.resume(returning: [row])
    }
}

@main @MainActor
enum CalendarTests {
    static func wait(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(3))
        }
        fatalError("Calendar check timed out on line \(line)")
    }

    static func main() async {
        let errors = AgendaModel.selfTest()
        precondition(errors.isEmpty, errors.joined(separator: ", "))
        let source = SyntheticSource()
        let changes = NotificationCenter()
        var zone = TimeZone(identifier: "America/Los_Angeles")!
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        func day(_ m: Int, _ d: Int) -> Date {
            local.date(from: DateComponents(year: 2024, month: m, day: d))!
        }
        var now = day(2, 29)
        let agenda = AgendaModel(source: { source }, now: { now }, zone: { zone }, changes: changes)
        agenda.connect()
        agenda.setVisible(true)
        agenda.refresh()
        precondition(!agenda.connected && source.grants.isEmpty && !agenda.isLoading && source.months.isEmpty)

        agenda.connect()
        await wait { source.grants.count == 1 }
        source.grants.removeFirst().resume(returning: false)
        await wait { !agenda.isLoading }
        precondition(!agenda.connected && !agenda.status.isEmpty && source.months.isEmpty)
        agenda.connect()
        await wait { source.grants.count == 1 }
        agenda.setVisible(false)
        source.grants.removeFirst().resume(returning: true)
        await wait { source.cancelled == 1 }
        precondition(!agenda.connected && source.months.isEmpty && !agenda.isLoading)

        agenda.setVisible(true)
        agenda.connect()
        agenda.connect()
        await wait { source.grants.count == 1 }
        source.grants.removeFirst().resume(returning: true)
        await wait { source.months.count == 1 }
        precondition(agenda.connected && source.months[0] == DateInterval(start: day(2, 1), end: day(3, 1)))
        agenda.moveMonth(1)
        await wait { source.months.count == 2 }
        precondition(source.months[1] == DateInterval(start: day(3, 1), end: day(4, 1)))
        source.finish(1)
        await wait { !agenda.isLoading }
        source.finish(0)
        await wait { source.cancelled == 2 }
        precondition(agenda.events.map(\.id) == ["1"])
        agenda.select(day(3, 1))
        precondition(agenda.events(on: day(3, 1)).count == 1 && !agenda.isLoading && source.months.count == 2)

        changes.post(name: .EKEventStoreChanged, object: nil)
        await wait { source.months.count == 3 }
        precondition(agenda.events.isEmpty)
        source.results.removeValue(forKey: 2)!.resume(throwing: AgendaFailure.denied)
        await wait { !agenda.connected }
        precondition(agenda.events.isEmpty && !agenda.status.isEmpty)
        agenda.connect()
        await wait { !source.grants.isEmpty }
        source.grants.removeFirst().resume(returning: true)
        await wait { source.months.count == 4 }
        agenda.setVisible(false)
        source.finish(3)
        await wait { source.cancelled == 3 }
        precondition(agenda.connected && agenda.events.isEmpty && !agenda.isLoading)
        changes.post(name: .EKEventStoreChanged, object: nil)
        agenda.refresh()
        agenda.goToday()
        precondition(source.months.count == 4 && !agenda.isLoading)
        agenda.setVisible(true)
        await wait { source.months.count == 5 }
        precondition(source.grants.isEmpty)
        source.finish(4)
        await wait { !agenda.isLoading }
        now = day(3, 1)
        changes.post(name: .NSCalendarDayChanged, object: nil)
        await wait { source.months.count == 6 }
        precondition(agenda.selectedDate == now && agenda.events.isEmpty)
        agenda.disconnect()
        source.finish(5)
        await wait { source.cancelled == 4 }
        precondition(!agenda.connected && agenda.events.isEmpty && !agenda.isLoading)

        agenda.select(day(3, 15))
        zone = TimeZone(identifier: "Asia/Shanghai")!
        local.timeZone = zone
        changes.post(name: .NSSystemTimeZoneDidChange, object: nil)
        await wait { agenda.selectedDate == day(3, 15) }
        agenda.connect()
        await wait { !source.grants.isEmpty }
        source.grants.removeFirst().resume(returning: true)
        await wait { source.months.count == 7 }
        agenda.setDemo(true)
        let demoRows = agenda.events
        source.finish(6)
        await wait { source.cancelled == 5 }
        precondition(!demoRows.isEmpty && agenda.events == demoRows && !agenda.connected && agenda.isDemo)
        agenda.setDemo(false)
        precondition(agenda.events.isEmpty && !agenda.connected)
        agenda.connect()
        await wait { !source.grants.isEmpty }
        agenda.stop()
        source.grants.removeFirst().resume(returning: true)
        await wait { source.cancelled == 6 }
        precondition(!agenda.isLoading && !agenda.connected && source.results.isEmpty && source.months.count == 7)
        // Independent displays must not force one another's date, request
        // intervening months, duplicate a spanning event, or retain hidden data.
        let a = NSObject(), b = NSObject()
        agenda.setVisibleMonth(day(3, 28), for: ObjectIdentifier(a))
        agenda.setVisibleMonth(day(8, 1), for: ObjectIdentifier(b))
        agenda.setVisible(true)
        agenda.connect()
        await wait { source.grants.count == 1 }
        source.grants.removeFirst().resume(returning: true)
        await wait { source.months.count == 8 }
        precondition(source.months[7].start == day(3, 1))
        let shared = AgendaEvent(id: "multi", title: "跨月", start: day(3, 30), end: day(8, 2), allDay: true)
        source.results.removeValue(forKey: 7)!.resume(returning: [shared])
        await wait { source.months.count == 9 }
        precondition(source.months[8].start == day(8, 1))
        source.results.removeValue(forKey: 8)!.resume(returning: [shared])
        await wait { !agenda.isLoading }
        precondition(agenda.events == [shared] && agenda.events(on: day(8, 1)) == [shared])
        agenda.setVisibleMonth(day(8, 15), for: ObjectIdentifier(a))
        await wait { source.months.count == 10 }
        precondition(source.months[9].start == day(8, 1))
        agenda.setVisibleMonth(nil, for: ObjectIdentifier(b))
        source.finish(9)
        await wait { !agenda.isLoading }
        precondition(agenda.events.map(\.id) == ["9"] && source.months.count == 10)
        agenda.setVisibleMonth(nil, for: ObjectIdentifier(a))
        agenda.setVisible(false)
        precondition(agenda.events.isEmpty && !agenda.isLoading && source.results.isEmpty)
        agenda.stop()
        print("PASS: synthetic calendar boundaries, DST, multi-display month isolation, permissions, store changes, cancellation and stale results")
    }
}
