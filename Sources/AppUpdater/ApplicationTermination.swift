import AppKit

// Adapted from mxcl/AppUpdater 4.2.2. AppKit can wait in a nested loop
// for a .terminateLater reply, which may itself need the main queue.
@MainActor
enum ApplicationTermination {
    static func schedule(_ terminate: @escaping @MainActor () -> Void) {
        // Get out of the caller's job before registering a run-loop block.
        DispatchQueue.main.async {
            RunLoop.main.perform(inModes: [.default, .modalPanel, .eventTracking]) {
                MainActor.assumeIsolated {
                    // A later job may have opened its own nested loop. Only
                    // terminate once the queue can service the delegate's reply.
                    if canProcessReply() {
                        terminate()
                    } else {
                        schedule(terminate)
                    }
                }
            }
        }
    }

    private static func canProcessReply() -> Bool {
        let probe = Probe()
        DispatchQueue.main.async { probe.ran = true }
        let mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain()) ?? .defaultMode
        CFRunLoopRunInMode(mode, 0, true)
        return probe.ran
    }

    private final class Probe {
        var ran = false
    }
}
