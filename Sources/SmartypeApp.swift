import AppKit
import Carbon.HIToolbox
import IOKit.hid

@main
struct SmartypeApp {
    static func main() {
        let app = NSApplication.shared
        let controller = MenuController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

private final class BindingItem: NSMenuItem {
    let trigger: GestureTrigger
    let gestureAction: GestureAction

    init(trigger: GestureTrigger, action: GestureAction, title: String) {
        self.trigger = trigger
        self.gestureAction = action
        super.init(title: title, action: nil, keyEquivalent: "")
    }

    required init(coder: NSCoder) { fatalError("Programmatic menu item") }
}

private final class MenuController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let reader = SmartypeReader()
    private let defaults = UserDefaults.standard
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var swipe = FourFingerSwipe()
    private var threeSwipe = FourFingerSwipe(fingerCount: 3, settleTime: 0.085)
    private var passiveFired = false
    private var pinchNavigation = PinchNavigation()
    private var deferredPinch: DispatchWorkItem?
    private var closingCheck: DispatchWorkItem?
    private var trackpad = TrackpadEngine()
    private let output = TrackpadOutput()
    private var precisionStartup = PrecisionStartupPolicy()
    private var sleeping = false
    private var pendingPermissionCheck: Timer?
    private var pendingQuit: Timer?
    private var preparingToQuit = false
    private var restartRequested = false
    private let observeOnly = CommandLine.arguments.contains("--observe-only")
    private var menuOpen = false
    private var lastFrameHadContact = false
    private var latestIssue: String?
    private var frames = Array(repeating: 0, count: 5)
    private var actionCount = 0
    private var checkingForUpdates = false

    private let repositoryURL = URL(string: "https://github.com/XR-Vibe-Lab/PICO-Smartype-Plus")!
    private let releasesURL = URL(string: "https://github.com/XR-Vibe-Lab/PICO-Smartype-Plus/releases")!
    private let latestReleaseAPIURL = URL(
        string: "https://api.github.com/repos/XR-Vibe-Lab/PICO-Smartype-Plus/releases/latest"
    )!

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
    }

    private var versionDescription: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        return "\(shortVersion)（构建 \(build)）"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        reader.onFrame = { [weak self] frame in self?.receive(frame) }
        reader.onStatus = { [weak self] _ in self?.connectionChanged() }
        reader.onReleaseFailure = { [weak self] error in
            self?.latestIssue = error.localizedDescription
            NSLog("PICO Smartype+: %@", error.localizedDescription)
        }
        configureSettings()
        synchronizeReaderWithPermissions()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        refreshIcon()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.synchronizeReaderWithPermissions()
            self.refreshIcon()
        }
        pendingPermissionCheck = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !preparingToQuit else { return .terminateLater }
        preparingToQuit = true
        spaceChanged()
        _ = trackpad.cancel()
        output.stop()
        if reader.pendingHandback == nil || restartRequested {
            return prepareForExit() ? .terminateNow : .terminateCancel
        }

        let delay = reader.isFullMode && lastFrameHadContact ? 0.8 : 0.01
        let timeout = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.finishPendingQuit()
        }
        pendingQuit = timeout
        RunLoop.main.add(timeout, forMode: .common)
        return .terminateLater
    }

    private func finishPendingQuit() {
        guard let pendingQuit else { return }
        pendingQuit.invalidate()
        self.pendingQuit = nil
        guard let original = reader.pendingHandback, prepareForExit() else {
            NSApp.reply(toApplicationShouldTerminate: false)
            return
        }
        BluetoothHandback.restore(original) { restored in
            if !restored {
                let alert = NSAlert()
                alert.messageText = "未能确认 Smartype 已重新连接"
                alert.informativeText = "如果触控板没有响应，请开合一次键盘，或在系统蓝牙设置中重新连接 PICO Smartype。"
                alert.addButton(withTitle: "退出")
                NSApp.activate()
                alert.runModal()
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    // Decide before applicationWillTerminate, while a failed close can still be retried.
    private func prepareForExit() -> Bool {
        while !reader.stop() {
            let alert = NSAlert()
            alert.messageText = "未能释放 Smartype 触控板"
            alert.informativeText = (latestIssue ?? "触控板可能暂时无法使用。") +
                " 如果仍然无法移动光标，请开合键盘以重新连接。"
            alert.addButton(withTitle: "重试")
            alert.addButton(withTitle: "取消退出")
            alert.addButton(withTitle: "仍然退出")
            NSApp.activate()
            switch alert.runModal() {
            case .alertFirstButtonReturn: continue
            case .alertThirdButtonReturn: return true
            default:
                restartRequested = false
                preparingToQuit = false
                precisionStartup.resetAttempt()
                return false
            }
        }
        if restartRequested {
            do {
                try AppRelaunch.schedule(application: Bundle.main.bundleURL,
                                         afterExit: ProcessInfo.processInfo.processIdentifier)
            } catch {
                latestIssue = "无法重启 App：\(error.localizedDescription)"
                restartRequested = false
                preparingToQuit = false
                synchronizeReaderWithPermissions()
                NSSound.beep()
                return false
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingPermissionCheck?.invalidate()
        pendingQuit?.invalidate()
        spaceChanged()
        output.stop()
        reader.onStatus = nil
        reader.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    private var inputAccess: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    private var accessibilityAccess: Bool {
        CGPreflightPostEventAccess()
    }

    private var needsPermissionRepair: Bool {
        !inputAccess || !accessibilityAccess
    }

    private var permissionsReady: Bool {
        inputAccess && accessibilityAccess
    }

    private var statusText: String {
        if !inputAccess { return "需要输入监控授权" }
        if !accessibilityAccess { return "需要辅助功能授权" }
        switch reader.status {
        case .waiting: return "等待 PICO Smartype 连接"
        case .connected: return "PICO Smartype 已连接"
        case .unavailable: return "无法读取 PICO 触控板"
        }
    }

    private func connectionChanged() {
        lastFrameHadContact = false
        resetPassive()
        _ = trackpad.cancel()
        output.stop()
        precisionStartup.resetAttempt()
        refreshIcon()
    }

    private func refreshIcon() {
        let ready = reader.status == .connected && accessibilityAccess
        let symbol = ready ? "keyboard" : "keyboard.badge.ellipsis"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "PICO Smartype+")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = statusText
    }

    private func receive(_ frame: TouchFrame) {
        guard permissionsReady else { return }
        let count = frame.contacts.count
        frames[count] += 1
        lastFrameHadContact = frame.hasContact
        if preparingToQuit {
            if pendingQuit != nil && !frame.hasContact {
                DispatchQueue.main.async { [weak self] in self?.finishPendingQuit() }
            }
            return
        }
        guard !observeOnly, !sleeping else { return }
        let time = ProcessInfo.processInfo.systemUptime
        if reader.isFullMode {
            for command in trackpad.handle(frame, at: time) {
                switch command {
                case .swipe(let count, let direction):
                    if !menuOpen { perform(.swipe(count, direction)) }
                case .pinch(let direction):
                    if !menuOpen { perform(.pinch(direction)) }
                default:
                    output.apply(command)
                }
            }
        } else {
            guard !menuOpen else { return }
            let four = swipe.recognize(frame, at: time, allowPinch: true)
            let three = threeSwipe.handle(frame, at: time)
            if !frame.hasContact { passiveFired = false }
            guard !passiveFired else { return }
            if let four {
                passiveFired = true
                switch four {
                case .swipe(let direction): perform(.swipe(4, direction))
                case .pinch(let direction): perform(.pinch(direction))
                }
            } else if let three {
                passiveFired = true
                perform(.swipe(3, three))
            }
        }
    }

    private func perform(_ trigger: GestureTrigger) {
        let selected = binding(for: trigger)
        if selected.action == .disabled { return }
        if case .pinch(let direction) = trigger, selected.action == trigger.defaultBinding.action {
            deferredPinch?.cancel()
            deferredPinch = nil
            performPinch(direction)
            return
        }

        let desktopBefore = selected.action == .showDesktop ? SystemOverlay.current() : nil
        if selected.perform() {
            if let desktopBefore {
                let now = ProcessInfo.processInfo.systemUptime
                pinchNavigation.reconcile(desktopBefore, at: now)
                pinchNavigation.didSend(pinchNavigation.showedDesktop ? .restoreWindows : .showDesktop, at: now)
            } else if [.nextSpace, .previousSpace, .missionControl, .appExpose].contains(selected.action) {
                spaceChanged()
            }
            actionCount += 1
        } else {
            latestIssue = "\(trigger.title) · 动作未执行"
        }
    }

    private func performPinch(_ direction: PinchDirection, deferred: Bool = false) {
        let trigger = GestureTrigger.pinch(direction)
        guard let snapshot = SystemOverlay.current() else {
            if !deferred { latestIssue = "\(trigger.title) · 动作未执行" }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        switch pinchNavigation.action(for: direction, observing: snapshot, at: now, deferred: deferred) {
        case .ignore:
            return
        case .wait:
            let check = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.deferredPinch = nil
                self.performPinch(direction, deferred: true)
            }
            deferredPinch = check
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: check)
        case .send(let action):
            guard SystemOverlay.send(action) else {
                latestIssue = "\(trigger.title) · 动作未执行"
                return
            }
            pinchNavigation.didSend(action, at: now)
            actionCount += 1
            if action == .closeApplications { checkApplicationsClosed() }
        }
    }

    private func checkApplicationsClosed() {
        closingCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, let snapshot = SystemOverlay.current() else { return }
            self.closingCheck = nil
            let now = ProcessInfo.processInfo.systemUptime
            if self.pinchNavigation.shouldRetryClosing(observing: snapshot, at: now) {
                _ = SystemOverlay.send(.closeApplications)
            } else {
                self.pinchNavigation.reconcile(snapshot, at: now)
            }
        }
        closingCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: check)
    }

    @objc private func spaceChanged() {
        deferredPinch?.cancel()
        deferredPinch = nil
        closingCheck?.cancel()
        closingCheck = nil
        pinchNavigation = PinchNavigation()
    }

    private func binding(for trigger: GestureTrigger) -> GestureBinding {
        if let data = defaults.data(forKey: "binding.\(trigger.key)"),
           let stored = try? JSONDecoder().decode(GestureBinding.self, from: data) {
            return stored
        }
        return trigger.defaultBinding
    }

    private func save(_ binding: GestureBinding, for trigger: GestureTrigger) {
        guard let data = try? JSONEncoder().encode(binding) else { return }
        defaults.set(data, forKey: "binding.\(trigger.key)")
    }

    private func resetPassive(wait: Bool = false) {
        swipe.reset(waitForRelease: wait)
        threeSwipe.reset(waitForRelease: wait)
        passiveFired = wait
    }

    private func configureSettings() {
        trackpad.tapToClick = defaults.bool(forKey: "tapToClick")
        trackpad.doubleClickInterval = NSEvent.doubleClickInterval
        output.naturalScroll = defaults.object(forKey: "naturalScroll") as? Bool ?? true
        output.sensitivity = defaults.object(forKey: "pointerSensitivity") as? Double ?? 1
        output.scrollSpeed = defaults.object(forKey: "scrollSpeed") as? Double ?? 1
    }

    private func synchronizeReaderWithPermissions() {
        guard !preparingToQuit else { return }
        guard permissionsReady, !sleeping else {
            precisionStartup.resetAttempt()
            spaceChanged()
            _ = trackpad.cancel()
            output.stop()
            reader.stop()
            return
        }
        reader.start()
        reader.retry()
        updatePrecisionMode()
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        resetPassive(wait: lastFrameHadContact)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addItem(statusText, to: menu)
        addItem(needsPermissionRepair ? "修复权限…" : "权限与修复…",
                to: menu, action: #selector(showPermissionRepair))
        if !accessibilityAccess {
            addItem("授权辅助功能…", to: menu, action: #selector(requestAccessibility))
        }
        if !inputAccess {
            addItem("授权输入监控…", to: menu, action: #selector(requestInput))
        }

        menu.addItem(.separator())
        let settings = submenu("手势设置", in: menu)
        let three = submenu("三指滑动", in: settings)
        let four = submenu("四指滑动", in: settings)
        for direction in Direction.allCases {
            addBindingMenu(.swipe(3, direction), to: three)
            addBindingMenu(.swipe(4, direction), to: four)
        }
        for direction in PinchDirection.allCases {
            addBindingMenu(.pinch(direction), to: settings)
        }

        menu.addItem(.separator())
        let natural = addItem("自然滚动", to: menu, action: #selector(toggleNaturalScroll))
        natural.state = output.naturalScroll ? .on : .off
        let tap = addItem("轻点来点按", to: menu, action: #selector(toggleTapToClick))
        tap.state = trackpad.tapToClick ? .on : .off
        addScaleMenu("指针灵敏度", key: "pointerSensitivity", value: output.sensitivity, to: menu)
        addScaleMenu("滚动速度", key: "scrollSpeed", value: output.scrollSpeed, to: menu)

        menu.addItem(.separator())
        addItem("输入诊断…", to: menu, action: #selector(showDiagnostics))
        addItem("版本 \(versionDescription)", to: menu)
        addItem("检查更新…", to: menu, action: #selector(checkForUpdates))
        addItem("关于 PICO Smartype+…", to: menu, action: #selector(showAbout))
        addItem("重启 PICO Smartype+", to: menu, action: #selector(restart))
        addItem("退出 PICO Smartype+", to: menu, action: #selector(quit), shortcut: "q")
    }

    private func submenu(_ title: String, in menu: NSMenu) -> NSMenu {
        let item = addItem(title, to: menu)
        let children = NSMenu(title: title)
        children.autoenablesItems = false
        item.submenu = children
        item.isEnabled = true
        return children
    }

    private func addBindingMenu(_ trigger: GestureTrigger, to menu: NSMenu) {
        let current = binding(for: trigger)
        let choices = submenu(trigger.title, in: menu)
        for action in GestureAction.allCases {
            let title = action == .custom ? "录制自定义快捷键…" : action.title
            let item = BindingItem(trigger: trigger, action: action, title: title)
            item.target = self
            item.action = #selector(changeBinding(_:))
            item.state = current.action == action ? .on : .off
            choices.addItem(item)
        }
    }

    private func addScaleMenu(_ title: String, key: String, value: Double, to menu: NSMenu) {
        let current = value.formatted(.number.precision(.fractionLength(0...2)))
        let choices = submenu("\(title)（\(current)×）", in: menu)
        for scale in [0.5, 0.75, 1, 1.25, 1.5, 2] {
            let label = scale.formatted(.number.precision(.fractionLength(0...2)))
            let item = addItem("\(label)×", to: choices, action: #selector(changeScale(_:)))
            item.tag = Int(scale * 100)
            item.representedObject = key
            item.state = abs(scale - value) < 0.001 ? .on : .off
        }
    }

    @discardableResult
    private func addItem(
        _ title: String, to menu: NSMenu, action: Selector? = nil, shortcut: String = ""
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: shortcut)
        item.target = self
        item.isEnabled = action != nil
        menu.addItem(item)
        return item
    }

    @objc private func changeBinding(_ item: BindingItem) {
        if item.gestureAction == .custom {
            guard let shortcut = recordShortcut(for: item.trigger) else { return }
            save(GestureBinding(action: .custom, recorded: shortcut), for: item.trigger)
        } else {
            save(GestureBinding(action: item.gestureAction), for: item.trigger)
        }
    }

    private func recordShortcut(for trigger: GestureTrigger) -> KeyboardShortcut? {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = trigger.title
        alert.informativeText = "请按下包含 Command、Control 或 Option 的组合键，也可按 F1–F20。按 Esc 取消。"
        alert.addButton(withTitle: "取消")
        var shortcut: KeyboardShortcut?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == kVK_Escape {
                NSApp.stopModal(withCode: .cancel)
                return nil
            }
            if event.isARepeat { return nil }
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9,
                                kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16,
                                kVK_F17, kVK_F18, kVK_F19, kVK_F20]
            let hasModifier = !modifiers.intersection([.command, .control, .option]).isEmpty
            guard hasModifier || functionKeys.contains(Int(event.keyCode)) else {
                NSSound.beep()
                return nil
            }
            shortcut = KeyboardShortcut(keyCode: event.keyCode, flags: CGEventFlags(rawValue: UInt64(modifiers.rawValue)))
            NSApp.stopModal(withCode: .OK)
            return nil
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        alert.runModal()
        return shortcut
    }

    private func updatePrecisionMode() {
        guard !observeOnly else { return }
        guard precisionStartup.shouldAttempt(ready: reader.status == .connected && !reader.isFullMode) else { return }

        output.stop()
        _ = trackpad.cancel()
        do {
            try reader.setFullMode(true)
            latestIssue = nil
        } catch MouseInterfaceError.notFound {
            precisionStartup.resetAttempt()
            latestIssue = MouseInterfaceError.notFound.localizedDescription
        } catch {
            latestIssue = error.localizedDescription
        }
        refreshIcon()
    }

    @objc private func systemWillSleep() {
        sleeping = true
        synchronizeReaderWithPermissions()
    }

    @objc private func systemDidWake() {
        sleeping = false
        synchronizeReaderWithPermissions()
    }

    @objc private func displaysChanged() { output.refreshDisplays() }

    @objc private func toggleTapToClick() {
        defaults.set(!trackpad.tapToClick, forKey: "tapToClick")
        configureSettings()
    }

    @objc private func toggleNaturalScroll() {
        defaults.set(!output.naturalScroll, forKey: "naturalScroll")
        configureSettings()
    }

    @objc private func changeScale(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        defaults.set(Double(item.tag) / 100, forKey: key)
        configureSettings()
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "PICO Smartype+"
        alert.informativeText = """
        版本 \(versionDescription)

        PICO Smartype 的 macOS 触控板手势工具。
        开源协议：MIT License
        仓库：github.com/XR-Vibe-Lab/PICO-Smartype-Plus
        """
        let repositoryButton = alert.addButton(withTitle: "打开仓库")
        let releasesButton = alert.addButton(withTitle: "查看发布版本")
        alert.addButton(withTitle: "关闭")
        NSApp.activate()
        let response = alert.runModal()
        if selectedButton(in: alert, for: response) === repositoryButton {
            NSWorkspace.shared.open(repositoryURL)
        } else if selectedButton(in: alert, for: response) === releasesButton {
            NSWorkspace.shared.open(releasesURL)
        }
    }

    @objc private func checkForUpdates() {
        guard !checkingForUpdates else { return }
        checkingForUpdates = true
        var request = URLRequest(url: latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("PICO-Smartype-Plus/\(shortVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result: Result<GitHubRelease, Error>
            if let error {
                result = .failure(error)
            } else if let response = response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
                result = .failure(
                    NSError(
                        domain: "PICOSmartypePlusUpdate",
                        code: response.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "GitHub 返回了 HTTP \(response.statusCode)。"]
                    )
                )
            } else if let data {
                result = Result { try JSONDecoder().decode(GitHubRelease.self, from: data) }
            } else {
                result = .failure(
                    NSError(
                        domain: "PICOSmartypePlusUpdate",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "未收到 GitHub 的版本信息。"]
                    )
                )
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingForUpdates = false
                self.presentUpdateResult(result)
            }
        }.resume()
    }

    private func presentUpdateResult(_ result: Result<GitHubRelease, Error>) {
        let alert = NSAlert()
        switch result {
        case .success(let release):
            let releaseVersion = release.tagName.hasPrefix("v") ? String(release.tagName.dropFirst()) : release.tagName
            if ReleaseVersion.isNewer(release.tagName, than: shortVersion) {
                alert.messageText = "发现新版本 \(releaseVersion)"
                alert.informativeText = """
                当前版本：\(versionDescription)
                最新版本：\(releaseVersion)

                将打开 GitHub Releases。请自行下载、核验并安装更新。
                """
                let downloadButton = alert.addButton(withTitle: "打开下载页面")
                alert.addButton(withTitle: "稍后")
                NSApp.activate()
                if selectedButton(in: alert, for: alert.runModal()) === downloadButton {
                    NSWorkspace.shared.open(release.htmlURL)
                }
            } else {
                alert.messageText = "已是最新版本"
                alert.informativeText = "当前运行 \(versionDescription)，GitHub 最新稳定版本为 \(releaseVersion)。"
                let releasesButton = alert.addButton(withTitle: "查看发布版本")
                alert.addButton(withTitle: "关闭")
                NSApp.activate()
                if selectedButton(in: alert, for: alert.runModal()) === releasesButton {
                    NSWorkspace.shared.open(release.htmlURL)
                }
            }
        case .failure(let error):
            alert.messageText = "无法检查更新"
            alert.informativeText = """
            无法从 GitHub 获取最新 Release：\(error.localizedDescription)

            检查更新只会在你点击此菜单时访问 GitHub，不会上传触控板数据。
            """
            let releasesButton = alert.addButton(withTitle: "打开发布页面")
            alert.addButton(withTitle: "关闭")
            NSApp.activate()
            if selectedButton(in: alert, for: alert.runModal()) === releasesButton {
                NSWorkspace.shared.open(releasesURL)
            }
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func requestAccessibility() {
        if !CGRequestPostEventAccess() {
            openPrivacyPane("Privacy_Accessibility")
        }
        synchronizeReaderWithPermissions()
        refreshIcon()
    }

    @objc private func requestInput() {
        if !IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) {
            openPrivacyPane("Privacy_ListenEvent")
        }
        synchronizeReaderWithPermissions()
        refreshIcon()
    }

    @objc private func showPermissionRepair() {
        let alert = NSAlert()
        alert.messageText = "PICO Smartype+ 权限修复"
        let input = inputAccess ? "已授权" : "未授权"
        let accessibility = accessibilityAccess ? "已授权" : "未授权"
        let guidance: String
        if needsPermissionRepair {
            guidance = """
            本次运行版本缺少必要权限。系统设置里遗留的旧测试版本可能仍显示已开启，请以这里的检测结果为准。

            打开对应设置后，为“PICO Smartype+”重新开启权限，再回到菜单重新检查。
            """
        } else {
            guidance = "当前运行版本已获得输入监控和辅助功能权限。"
        }
        alert.informativeText = """
        输入监控：\(input)
        辅助功能：\(accessibility)

        \(guidance)
        """
        var primaryAction: (() -> Void)?
        if !inputAccess {
            alert.addButton(withTitle: "打开输入监控")
            primaryAction = { [weak self] in self?.requestInput() }
        }
        if !accessibilityAccess {
            if primaryAction == nil {
                alert.addButton(withTitle: "打开辅助功能")
                primaryAction = { [weak self] in self?.requestAccessibility() }
            } else {
                alert.addButton(withTitle: "打开辅助功能")
            }
        }
        let clearButton = alert.addButton(withTitle: "清空并重新申请权限…")
        alert.addButton(withTitle: "关闭")
        NSApp.activate()
        let response = alert.runModal()
        if selectedButton(in: alert, for: response) === clearButton {
            confirmAndClearPermissions()
        } else if response == .alertFirstButtonReturn {
            primaryAction?()
        } else if response == .alertSecondButtonReturn && !inputAccess && !accessibilityAccess {
            requestAccessibility()
        }
    }

    private func selectedButton(
        in alert: NSAlert, for response: NSApplication.ModalResponse
    ) -> NSButton? {
        let first = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let index = Int(response.rawValue - first)
        guard alert.buttons.indices.contains(index) else { return nil }
        return alert.buttons[index]
    }

    private func confirmAndClearPermissions() {
        let confirmation = NSAlert()
        confirmation.messageText = "清空 PICO Smartype+ 权限？"
        confirmation.informativeText = """
        将清空此 Mac 上“PICO Smartype+”的输入监控和辅助功能授权记录，并立刻停止触控板接管。

        清空后需要在系统设置中重新开启这两项权限。
        """
        confirmation.addButton(withTitle: "清空并打开设置")
        confirmation.addButton(withTitle: "取消")
        NSApp.activate()
        guard confirmation.runModal() == .alertFirstButtonReturn else { return }

        guard reader.stop() else {
            let failure = NSAlert()
            failure.messageText = "请先释放 Smartype 触控板"
            failure.informativeText = latestIssue ?? "稍后重试。"
            failure.runModal()
            return
        }
        do {
            try clearPermissionRecords()
            synchronizeReaderWithPermissions()
            refreshIcon()
            openPrivacyPane("Privacy_ListenEvent")
        } catch {
            latestIssue = "无法清空权限：\(error.localizedDescription)"
            let failure = NSAlert(error: error)
            failure.messageText = "无法清空 PICO Smartype+ 权限"
            failure.runModal()
        }
    }

    private func clearPermissionRecords() throws {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.ryanzhao.smartypegestures"
        for service in ["ListenEvent", "Accessibility"] {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            task.arguments = ["reset", service, bundleID]
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                throw NSError(
                    domain: "SmartypePermissions",
                    code: Int(task.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: "系统未能清空 \(service) 授权记录。"]
                )
            }
        }
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func showDiagnostics() {
        let alert = NSAlert()
        alert.messageText = "PICO Smartype+ 输入诊断"
        let counts = (1...4).map { "\($0) 指 \(frames[$0]) 帧" }.joined(separator: " · ")
        let inputPermission = inputAccess ? "已授权" : "待授权"
        let accessibilityPermission = accessibilityAccess ? "已授权" : "待授权"
        let error: String
        if case .unavailable(let code) = reader.status {
            error = "\nHID 错误 \(String(format: "0x%08X", UInt32(bitPattern: code)))"
        } else {
            error = ""
        }
        let issue = latestIssue.map { "\n最近问题：\($0)" } ?? ""
        let inputMode = observeOnly ? "只读诊断" : (reader.isFullMode ? "完整触控板" : "原始输入")
        alert.informativeText = """
        \(statusText) · \(inputMode)
        \(counts)
        已发送的手势动作 \(actionCount) 次 · 输入监控\(inputPermission) · 辅助功能\(accessibilityPermission)\(error)\(issue)
        """
        alert.addButton(withTitle: "关闭")
        NSApp.activate()
        alert.runModal()
    }

    @objc private func restart() {
        guard !preparingToQuit else { return }
        restartRequested = true
        NSApp.terminate(nil)
    }

}
