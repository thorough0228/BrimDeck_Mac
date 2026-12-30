import EventKit
import Foundation

/// The store and EKEvent instances stay on a background actor. Only value snapshots leave it.
actor EventKitAgenda: AgendaSource {
    private lazy var store = EKEventStore()

    func authorize() async throws -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return true
        case .denied, .restricted: return false
        case .notDetermined, .writeOnly:
            try Task.checkCancellation()
            guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
                throw AgendaFailure.unavailable
            }
            return try await store.requestFullAccessToEvents()
        @unknown default: return false
        }
    }

    func read(_ month: DateInterval) throws -> [AgendaEvent] {
        try Task.checkCancellation()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw AgendaFailure.denied }
        let predicate = store.predicateForEvents(withStart: month.start, end: month.end, calendars: nil)
        var rows: [AgendaEvent] = []
        store.enumerateEvents(matching: predicate) { event, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard let start = event.startDate, let end = event.endDate, event.status != .canceled else { return }
            let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let id = event.calendarItemIdentifier + "-" + String(start.timeIntervalSinceReferenceDate)
            rows.append(AgendaEvent(id: id, title: title.isEmpty ? "无标题" : title,
                                    start: start, end: end, allDay: event.isAllDay))
        }
        try Task.checkCancellation()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw AgendaFailure.denied }
        return AgendaEvent.ordered(rows, in: month)
    }
}
