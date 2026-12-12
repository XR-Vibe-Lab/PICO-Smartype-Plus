import Foundation

struct OverlaySnapshot: Equatable {
    let applicationsVisible: Bool
    let desktopSurfaceVisible: Bool
}

struct PinchNavigation {
    enum Action: Equatable {
        case openApplications, closeApplications, showDesktop, restoreWindows

        var title: String {
            switch self {
            case .openApplications: return "打开应用列表"
            case .closeApplications: return "关闭应用列表"
            case .showDesktop: return "显示桌面"
            case .restoreWindows: return "恢复窗口"
            }
        }

        func isComplete(in snapshot: OverlaySnapshot) -> Bool {
            switch self {
            case .openApplications: return snapshot.applicationsVisible
            case .closeApplications: return !snapshot.applicationsVisible
            case .showDesktop: return snapshot.desktopSurfaceVisible
            case .restoreWindows: return !snapshot.desktopSurfaceVisible
            }
        }
    }

    enum Decision: Equatable {
        case send(Action)
        case wait
        case ignore
    }

    private struct Transition {
        let action: Action
        let time: TimeInterval
        var retriedClosing = false
    }

    private var transition: Transition?
    private(set) var showedDesktop = false

    mutating func action(
        for direction: PinchDirection, observing snapshot: OverlaySnapshot,
        at time: TimeInterval, deferred: Bool = false
    ) -> Decision {
        if let pending = transition {
            if pending.action.isComplete(in: snapshot) {
                transition = nil
            } else if time - pending.time < 0.7 {
                switch (pending.action, direction) {
                case (.openApplications, .outward), (.showDesktop, .inward): return .wait
                default: return .ignore
                }
            } else {
                transition = nil
                if deferred { return .ignore }
            }
        }
        reconcile(snapshot, at: time)

        if snapshot.applicationsVisible {
            return direction == .outward ? .send(.closeApplications) : .ignore
        }
        if showedDesktop {
            return direction == .inward ? .send(.restoreWindows) : .ignore
        }
        return .send(direction == .inward ? .openApplications : .showDesktop)
    }

    mutating func didSend(_ action: Action, at time: TimeInterval) {
        transition = Transition(action: action, time: time)
        if action == .showDesktop { showedDesktop = true }
        if action == .restoreWindows { showedDesktop = false }
    }

    mutating func reconcile(_ snapshot: OverlaySnapshot, at time: TimeInterval) {
        if let pending = transition, pending.action.isComplete(in: snapshot) || time - pending.time >= 0.7 {
            transition = nil
        }
        if !snapshot.desktopSurfaceVisible && transition?.action != .showDesktop {
            showedDesktop = false
        }
    }

    mutating func shouldRetryClosing(observing snapshot: OverlaySnapshot, at time: TimeInterval) -> Bool {
        guard var pending = transition, pending.action == .closeApplications,
              !pending.retriedClosing, snapshot.applicationsVisible, time - pending.time >= 0.24,
              time - pending.time < 0.7 else { return false }
        pending.retriedClosing = true
        transition = pending
        return true
    }
}
