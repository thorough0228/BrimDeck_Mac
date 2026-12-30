import Foundation

@MainActor
private final class FakeAlerts: SystemAlerting {
    var authorizations: [CheckedContinuation<Bool, Error>] = []
    var schedules: [(String, Date, CheckedContinuation<Void, Error>)] = []
    var active: [String: Date] = [:]
    var cancelled: [String] = []
    var calls = 0

    func authorize() async throws -> Bool {
        calls += 1
        return try await withCheckedThrowingContinuation { authorizations.append($0) }
    }
    func schedule(id: String, at: Date) async throws {
        calls += 1
        try await withCheckedThrowingContinuation { schedules.append((id, at, $0)) }
        // Deliberately ignores cancellation and succeeds late.
        active[id] = at
    }
    func cancel(ids: [String]) {
        calls += 1
        cancelled += ids
        for id in ids { active[id] = nil }
    }
    func complete(_ index: Int = 0) { schedules.remove(at: index).2.resume() }
    func grant(_ value: Bool) { authorizations.removeFirst().resume(returning: value) }
}

@MainActor
enum InboxChecks {
    static func run() async {
        let clock = TestClock()
        let fake = FakeAlerts()
        let box = InboxModel(alerts: fake, now: clock.now)
        box.setVisible(true)
        for i in 0...104 {
            box.receive(key: "key-\(i)", title: "Codex", detail: "已完成", at: clock.now().addingTimeInterval(Double(-i)))
        }
        precondition(box.items.count == 100 && box.unreadCount == 100 && box.items.first?.date == clock.now())
        let id = box.items[0].id
        box.markRead(id)
        precondition(box.unreadCount == 99)
        box.remove(id)
        box.receive(key: "key-0", title: "Codex", detail: "已完成", at: clock.now())
        precondition(box.items.count == 99)
        box.remind(inMinutes: 0)
        box.remind(inMinutes: Int.max)
        precondition(box.pending.isEmpty)
        box.remind(inMinutes: 2)
        box.remind(inMinutes: 1)
        precondition(box.timerDeadline == clock.now().addingTimeInterval(60))
        box.markAllRead()
        box.clearRead()
        precondition(box.items.isEmpty && box.pending.count == 2)
        box.setVisible(false)
        precondition(box.timerDeadline == box.pending.first?.date)
        clock.advance(150)
        box.setVisible(true)
        box.setVisible(true)
        precondition(box.unreadCount == 2 && box.items.first!.date > box.items.last!.date && box.pending.isEmpty)
        precondition(box.timerDeadline == nil)
        precondition(fake.calls == 0)
        for _ in 0..<17 { box.remind(inMinutes: 5) }
        precondition(box.pending.count == 16)
        for alert in box.pending { box.cancel(alert.id) }
        box.markAllRead()
        box.clearRead()
        print("PASS · 去重、未读、删除、容量、隐藏后唤醒补记、无权限计时")

        box.remind(inMinutes: 2)
        box.enableSystem()
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        box.disableSystem()
        fake.grant(true)
        await Task.yield()
        precondition(!box.systemEnabled && !box.isLoading && fake.schedules.isEmpty)
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        fake.grant(false)
        await eventually { !box.isLoading }
        precondition(!box.systemEnabled && box.pending.count == 1 && box.status.contains("权限"))
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        box.setVisible(false)
        fake.grant(true)
        await Task.yield()
        precondition(!box.systemEnabled && !box.isLoading && fake.schedules.isEmpty)
        box.setVisible(true)
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        box.setDemo(true)
        fake.grant(true)
        await Task.yield()
        box.setDemo(false)
        precondition(!box.systemEnabled && fake.schedules.isEmpty)
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        fake.grant(true)
        await eventually { fake.schedules.count == 1 }
        precondition(fake.schedules[0].1 == box.pending[0].date)
        let obsolete = fake.schedules[0].0
        box.disableSystem()
        precondition(fake.cancelled.contains(obsolete) && box.pending.count == 1)
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        fake.grant(true)
        await eventually { fake.schedules.count == 2 }
        let fresh = fake.schedules[1].0
        precondition(fresh != obsolete)
        fake.complete(1)
        await eventually { fake.active[fresh] != nil }
        fake.complete()
        await eventually { fake.cancelled.filter { $0 == obsolete }.count == 2 }
        precondition(fake.active.count == 1 && fake.active[fresh] == box.pending[0].date)
        print("PASS · 拒绝授权、授权时关闭与切演示、取消后重开、旧回调隔离")

        let realPending = box.pending
        let previousCalls = fake.calls
        box.setDemo(true)
        box.receive(key: "private", title: "x", detail: "x", at: clock.now())
        box.enableSystem()
        box.cancel(realPending[0].id)
        box.remind(inMinutes: 1)
        box.markAllRead()
        box.clearRead()
        clock.advance(65)
        box.setVisible(true)
        precondition(box.items.count == 1 && box.items.first?.isSession == false)
        box.disableSystem()
        box.setDemo(false)
        precondition(box.pending == realPending && box.items.isEmpty && box.systemEnabled && fake.calls == previousCalls)
        precondition(fake.active[fresh] == realPending[0].date)
        box.cancel(realPending[0].id)
        precondition(fake.active.isEmpty && box.pending.isEmpty)
        box.remind(inMinutes: 2)
        await eventually { fake.schedules.count == 1 }
        let cancelled = fake.schedules[0].0
        box.cancel(box.pending[0].id)
        fake.complete()
        await eventually { fake.cancelled.filter { $0 == cancelled }.count == 2 }
        precondition(fake.active.isEmpty)
        box.remind(inMinutes: 1)
        await eventually { fake.schedules.count == 1 }
        fake.schedules.removeFirst().2.resume(throwing: URLError(.cancelled))
        await eventually { box.status.contains("未安排") }
        precondition(box.pending.count == 1)
        box.setDemo(true)
        box.setDemo(false)
        await Task.yield()
        precondition(fake.schedules.isEmpty && box.status.contains("未安排"))
        box.setDemo(true)
        clock.advance(80)
        box.setDemo(false)
        precondition(box.items.count == 1 && box.unreadCount == 1 && box.pending.isEmpty)
        box.remind(inMinutes: 5)
        box.setDemo(true)
        await Task.yield()
        precondition(fake.schedules.isEmpty)
        box.setDemo(false)
        await eventually { fake.schedules.count == 1 }
        fake.complete()
        await eventually { fake.active.count == 1 }
        box.setDemo(true)
        box.stop()
        precondition(fake.active.isEmpty && box.items.isEmpty && !box.isDemo && box.pending.isEmpty)
        precondition(box.timerDeadline == nil)
        box.setVisible(true)
        box.enableSystem()
        await eventually { fake.authorizations.count == 1 }
        box.stop()
        fake.grant(true)
        await Task.yield()
        precondition(!box.systemEnabled && !box.isLoading && fake.schedules.isEmpty)
        print("PASS · 演示保留真实待发、模拟不外发、在途撤销、横幅失败保留计时、退出清理")
    }
}
