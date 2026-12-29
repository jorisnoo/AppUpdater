// Run as a separate process because successful termination exits the process.
// After swift test, compile from the package root with:
// swiftc -swift-version 6 -I .build/debug scripts/test_termination.swift .build/debug/{AppUpdater,Version}.o -o .build/test_termination
// .build/test_termination && .build/test_termination --deferred
import AppKit
@testable import AppUpdater

@MainActor
final class QuitDelegate: NSObject, NSApplicationDelegate {
    let updater = AppUpdater(owner: "test", repo: "test", automaticallyChecks: false)
    let deferred = CommandLine.arguments.contains("--deferred")
    var replied = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { updater.terminateApplication() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard deferred else { return .terminateNow }
        Task {
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard replied == deferred else { exit(1) }
        print("Quit completed (deferred: \(deferred))")
    }
}

let app = NSApplication.shared
let delegate = QuitDelegate()
app.delegate = delegate
DispatchQueue.global().asyncAfter(deadline: .now() + 5) { exit(2) }
app.run()
