import AppKit

@main
enum MacDeckEntry {
    @MainActor static func main() {
        // Hooks must finish without creating NSApplication, a status item, or a second data source.
        if IntegrationCLI.runIfNeeded() { return }
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments.first {
        case "--self-test":
            var errors = DeckLayout.selfTest() + IntegrationCLI.selfTest() + DashboardModel.selfTest()
                + NativeAudioChecks.selfTest() + MediaModel.selfTest()
                + NativeTransferChecks.selfTest() + TransferModel.selfTest()
            errors += MachineSample.enhancedSelfTest() + DevicePowerModel.selfTest()
                + AgendaModel.selfTest() + WeatherModel.selfTest() + InboxModel.selfTest()
            errors += PlannerModel.selfTest() + PlannerEditor.selfTest()
            errors += OfflineChecks.interactionChecks() + OfflineChecks.shortcutChecks()
            if !errors.isEmpty {
                for error in errors { print("FAIL: \(error)") }
                exit(1)
            }
            print("PASS: display geometry, simulated shortcut registration, integrations, dashboard, monitoring, device power, native audio, media, transfer, planner, calendar, weather and inbox")
            return
        case "--system-sample-test":
            guard arguments.count == 1 else { exit(1) }
            Task.detached {
                let passed = await SystemSampleCheck.run()
                exit(passed ? 0 : 1)
            }
            dispatchMain()
        case "--preview", "--smoke-test", "--music-smoke-test", "--transfer-smoke-test", "--system-smoke-test",
             "--today-smoke-test", "--planner-smoke-test", "--hover-smoke-test", "--navigation-smoke-test",
             "--usage-smoke-test", "--interaction-smoke-test", "--shelf-smoke-test", "--performance-test":
            do {
                if arguments.first == "--preview" {
                    guard arguments.count == 2 else { throw CheckFailure("--preview requires an output directory") }
                    try OfflineChecks.preview(at: URL(fileURLWithPath: arguments[1], isDirectory: true))
                } else if arguments.first == "--performance-test" {
                    guard let seconds = PerformanceCheck.duration(arguments.dropFirst()) else {
                        throw CheckFailure("--performance-test [10...600] (whole seconds)")
                    }
                    try OfflineChecks.withEventLoop { app in try await PerformanceCheck.run(app, seconds: seconds) }
                } else if arguments.first == "--navigation-smoke-test" {
                    try OfflineChecks.navigationSmoke(waitForClick: arguments.contains("--wait-for-click"))
                } else if arguments.first == "--hover-smoke-test" {
                    try OfflineChecks.hoverSmoke()
                } else if arguments.first == "--interaction-smoke-test" {
                    try OfflineChecks.interactionSmoke()
                } else if arguments.first == "--usage-smoke-test" {
                    try OfflineChecks.usageSmoke()
                } else if arguments.first == "--music-smoke-test" {
                    try OfflineChecks.musicSmoke()
                } else if arguments.first == "--system-smoke-test" {
                    try OfflineChecks.systemSmoke()
                } else if arguments.first == "--today-smoke-test" {
                    try OfflineChecks.todaySmoke()
                } else if arguments.first == "--planner-smoke-test" {
                    try OfflineChecks.plannerSmoke()
                } else if arguments.first == "--shelf-smoke-test" {
                    try OfflineChecks.shelfSmoke()
                } else if arguments.first == "--transfer-smoke-test" {
                    try OfflineChecks.transferSmoke(waitForClick: arguments.contains("--wait-for-click"))
                } else {
                    try OfflineChecks.smoke()
                }
            } catch {
                print("FAIL: \(error)")
                exit(1)
            }
            return
        default:
            break
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = DeckApplication()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
