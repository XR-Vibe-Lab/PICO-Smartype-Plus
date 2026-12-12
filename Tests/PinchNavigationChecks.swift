import Foundation

@main
enum PinchNavigationChecks {
    static func main() {
        let normal = OverlaySnapshot(applicationsVisible: false, desktopSurfaceVisible: false)
        let apps = OverlaySnapshot(applicationsVisible: true, desktopSurfaceVisible: false)
        let desktop = OverlaySnapshot(applicationsVisible: false, desktopSurfaceVisible: true)
        let stacked = OverlaySnapshot(applicationsVisible: true, desktopSurfaceVisible: true)
        var nav = PinchNavigation()
        precondition(nav.action(for: .inward, observing: normal, at: 1) == .send(.openApplications))
        nav.didSend(.openApplications, at: 1)
        precondition(nav.action(for: .outward, observing: normal, at: 1.12) == .wait)
        precondition(nav.action(for: .outward, observing: apps, at: 1.28, deferred: true) == .send(.closeApplications))
        nav.didSend(.closeApplications, at: 1.28)
        precondition(nav.action(for: .outward, observing: apps, at: 1.38) == .ignore)
        precondition(!nav.shouldRetryClosing(observing: apps, at: 1.39))
        precondition(nav.shouldRetryClosing(observing: apps, at: 1.63))
        precondition(!nav.shouldRetryClosing(observing: apps, at: 1.84))
        precondition(nav.action(for: .inward, observing: normal, at: 1.88) == .send(.openApplications))

        precondition(nav.action(for: .outward, observing: normal, at: 2) == .send(.showDesktop))
        nav.didSend(.showDesktop, at: 2)
        precondition(nav.action(for: .inward, observing: normal, at: 2.12) == .wait)
        precondition(nav.action(for: .inward, observing: desktop, at: 2.25, deferred: true) == .send(.restoreWindows))
        nav.didSend(.restoreWindows, at: 2.25)
        precondition(nav.action(for: .inward, observing: desktop, at: 2.35) == .ignore)
        precondition(nav.action(for: .inward, observing: normal, at: 2.55) == .send(.openApplications))

        nav.didSend(.showDesktop, at: 3)
        precondition(nav.action(for: .outward, observing: stacked, at: 3.5) == .send(.closeApplications))
        nav.didSend(.closeApplications, at: 3.5)
        precondition(nav.action(for: .inward, observing: desktop, at: 4) == .send(.restoreWindows))

        nav.didSend(.showDesktop, at: 5)
        nav.reconcile(normal, at: 5.7)
        precondition(nav.action(for: .inward, observing: normal, at: 5.9) == .send(.openApplications))

        var timedOut = PinchNavigation()
        timedOut.didSend(.openApplications, at: 6)
        precondition(timedOut.action(for: .outward, observing: normal, at: 6.9, deferred: true) == .ignore)
        print("PASS: state-aware Apps, desktop restore, fast reverse, close retry and timeout protection")
    }
}
