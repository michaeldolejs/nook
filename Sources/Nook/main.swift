import AppKit
import Combine
import SwiftUI

/// Transparent window above the menu bar that never takes focus from the app below.
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: CGRect(origin: .zero, size: NotchModel.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .mainMenu + 3
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Debug-only switches, enabled by environment variables when launched from a terminal.
enum Debug {
    static let capturable = ProcessInfo.processInfo.environment["NOOK_DEBUG_CAPTURE"] != nil
    static let startExpanded = ProcessInfo.processInfo.environment["NOOK_DEBUG_EXPANDED"] != nil
    /// NOOK_DEBUG_EXPANDED=agents opens the thread list instead of the player.
    static let startWithThreads = ProcessInfo.processInfo.environment["NOOK_DEBUG_EXPANDED"] == "agents"
    /// NOOK_DEBUG_HOVER=1 starts as if the pointer were on the music side.
    static let hoverMusic = ProcessInfo.processInfo.environment["NOOK_DEBUG_HOVER"] != nil
    /// NOOK_DEBUG_BATTERY=low (or charged, connected, disconnected) shows that notice at start.
    static let batteryEvent = ProcessInfo.processInfo.environment["NOOK_DEBUG_BATTERY"].flatMap(BatteryEvent.init)
    /// NOOK_DEBUG_DISPLAY=1 adds a monitor to the settings' map, to see it without one.
    static let extraDisplays = ProcessInfo.processInfo.environment["NOOK_DEBUG_DISPLAY"] == nil ? [] : [
        Display(id: "debug", name: "DELL U2725QE", frame: CGRect(x: -425, y: 1112, width: 2560, height: 1440),
                hasNotch: false, isBuiltIn: false, isMain: false)]
    /// NOOK_DEBUG_SETTINGS=Battery opens the settings window on that pane.
    static let settingsPane = ProcessInfo.processInfo.environment["NOOK_DEBUG_SETTINGS"].flatMap(SettingsView.Pane.init)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = NotchModel()
    private let media = MediaController()
    private let battery = BatteryMonitor()
    private let focus = FocusMonitor()
    private lazy var settingsState: SettingsState = {
        let state = SettingsState()
        if let pane = Debug.settingsPane { state.pane = pane }
        // The test buttons skip the on/off switches, so they always show something.
        state.testBattery = { [weak self] event in
            guard let self else { return }
            self.model.show(.battery(level: self.battery.level, event))
        }
        state.testFocus = { [weak self] in
            self?.model.show(.focus(FocusChange(name: "Do Not Disturb", symbol: "moon.fill", isOn: true)))
        }
        return state
    }()
    private let volume = VolumeMonitor()
    private let capture = CaptureWatcher()
    private let mediaKeys = MediaKeyTap()
    private var askedForAccessibility = false
    private var mediaIdleWork: DispatchWorkItem?
    private let panel = NotchPanel()

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    /// The player opened by itself for a new song; it closes again on its own.
    private var peekWork: DispatchWorkItem?
    /// Which half of the notch the pending hover-open is for.
    private var openTarget: NotchModel.Panel?
    private let sync = AgentSync()
    private let updater = AutoUpdater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.registerDefaults()
        setUpMainMenu()
        applyDockIcon()

        panel.contentView = NSHostingView(rootView: NotchView(model: model, media: media, battery: battery))
        applySharingType()
        layout()
        panel.orderFrontRegardless()
        model.panel = Debug.startWithThreads ? .agents : .player
        model.expanded = Debug.startExpanded
        if Debug.hoverMusic { model.hovering = true; model.hoveringMusic = true }
        if let event = Debug.batteryEvent {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.batteryChanged(self.battery.level, event) }
        }
        if Debug.settingsPane != nil { DispatchQueue.main.async { self.openSettings() } }

        media.start()
        battery.start()
        volume.start()

        volume.onChange = { [weak self] value, muted in
            guard Prefs.bool(Prefs.showVolume) else { return }
            self?.model.show(.volume(value, muted: muted))
        }
        volume.onDeviceChange = { [weak self] name in
            guard Prefs.bool(Prefs.showDevice) else { return }
            self?.model.show(.device(name))
        }
        focus.onChange = { [weak self] change in self?.model.show(.focus(change)) }
        focus.setRunning(Prefs.bool(Prefs.showFocus))
        battery.onEvent = { [weak self] level, event in self?.batteryChanged(level, event) }
        capture.onChange = { [weak self] _ in self?.updatePanelVisibility() }
        // Mission Control has no notification; its full-screen shield window
        // (WindowManager, layer 19) gives it away. Window names would need the
        // screen recording permission, so owner and layer have to do.
        Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in self?.checkMissionControl() }
        // Safety net: after sleep or a display change the window may have been
        // taken off screen without Nook hiding it.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, !self.panelHidden, !self.panel.isVisible else { return }
            AgentBridge.log("window was off screen, showing it again")
            self.layout()
        }
        capture.start()
        mediaKeys.handler = { [weak self] key, isDown, modifiers in
            self?.handleVolumeKey(key, isDown: isDown, modifiers: modifiers) ?? false
        }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.updateMediaKeyTap() }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.model.pruneSessions()
            self?.publishAgents()
        }
        sync.onRemote = { [weak self] host, alerts, threads in
            guard let self else { return }
            self.model.setRemote(Prefs.bool(Prefs.showAgents) ? alerts.filter { Prefs.follows($0.source) } : [], from: host)
            if self.model.remoteSessions[host] ?? [] != threads { self.model.remoteSessions[host] = threads }
        }
        model.$alerts.combineLatest(model.$sessions, model.$recent)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.publishAgents() }
            .store(in: &cancellables)
        sync.start()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(updateAgentApps), name: name, object: nil)
        }
        updateAgentApps()
        refreshRecent()
        Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in self?.refreshRecent() }
        updater.start()
        ReleaseCheck.start()
        updateMediaKeyTap()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(agentNotified(_:)), name: AgentBridge.notification,
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(agentFinished(_:)), name: AgentBridge.finished,
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(agentCleared(_:)), name: AgentBridge.cleared,
            object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(openSettings), name: settingsRequest,
            object: nil, suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        media.$isPlaying
            .sink { [weak self] playing in self?.updateMediaVisibility(playing: playing) }
            .store(in: &cancellables)
        // Only a switch from one song to another counts; the first song read
        // at launch, or after nothing was playing, does not.
        media.$title
            .map { !$0.isEmpty }
            .removeDuplicates()
            .sink { [weak self] has in self?.model.hasTrack = has }
            .store(in: &cancellables)
        media.$title
            .removeDuplicates()
            .sink { [weak self] title in
                guard let self else { return }
                self.model.trackTitle = title
                // A paused song read at launch, or a player gone, shows or hides it.
                DispatchQueue.main.async { self.updateMediaVisibility(playing: self.media.isPlaying) }
            }
            .store(in: &cancellables)
        media.$playingElsewhere
            .removeDuplicates()
            .sink { [weak self] players in self?.model.playingSources = players }
            .store(in: &cancellables)
        media.$artist
            .removeDuplicates()
            .sink { [weak self] artist in self?.model.trackArtist = artist }
            .store(in: &cancellables)
        media.$title
            .removeDuplicates()
            .scan(("", "")) { ($0.1, $1) }
            .sink { [weak self] old, new in if !old.isEmpty, !new.isEmpty { self?.peekTrack(new) } }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(layout), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(openSettings), name: .nookOpenSettings, object: nil)
        center.addObserver(self, selector: #selector(prefsChanged), name: UserDefaults.didChangeNotification, object: nil)

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.mouseMoved()
            return event
        }) {
            monitors.append(local)
        }

        setUpStatusItem()
    }

    // MARK: Placement

    /// Always a single display, the one chosen in the settings. Remembered until
    /// the displays or the settings change, because every mouse move asks for it.
    private var screen: NSScreen? {
        if let chosenScreen { return chosenScreen }
        let screens = NSScreen.screens
        let displays = screens.map(\.display)
        let choice = DisplayChoice(rawValue: Prefs.string(Prefs.displayMode)) ?? .main
        let picked = DisplayChoice.pick(choice, id: Prefs.string(Prefs.displayID), from: displays)
        chosenScreen = zip(screens, displays).first { $1 == picked }?.0 ?? screens.first
        return chosenScreen
    }
    private var chosenScreen: NSScreen?

    /// Screenshots show Nook unless the user opts out. Recording and sharing are
    /// handled separately by `CaptureWatcher`, which hides the window entirely.
    private func applySharingType() {
        let hidden = Prefs.bool(Prefs.hideFromScreenshots) && !Debug.capturable
        let type: NSWindow.SharingType = hidden ? .none : .readOnly
        if panel.sharingType != type { panel.sharingType = type }
    }

    @objc private func layout() {
        chosenScreen = nil
        guard let screen else { return }
        model.updateGeometry(for: screen)
        let size = NotchModel.panelSize
        panel.setFrame(CGRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - size.height,
            width: size.width, height: size.height), display: true)
        // Closing the lid or plugging in a display can take the window off
        // screen; bring it back unless it is meant to be hidden.
        if !panelHidden { panel.alphaValue = 1; panel.orderFrontRegardless() }
    }

    @objc private func prefsChanged() {
        updateGame(NSWorkspace.shared.frontmostApplication)
        updateMediaKeyTap()
        focus.setRunning(Prefs.bool(Prefs.showFocus))
        applyDockIcon()
        applySharingType()
        layout()
        model.alerts.removeAll { !Prefs.follows($0.source) }
        updateAgentApps()
        // The thread list and widths read their settings directly.
        model.objectWillChange.send()
        if !Prefs.bool(Prefs.showMedia) { updateMediaVisibility(playing: false) }
        else { updateMediaVisibility(playing: media.isPlaying) }
    }

    private func batteryChanged(_ level: Int, _ event: BatteryEvent) {
        switch event {
        case .connected, .disconnected: guard Prefs.bool(Prefs.showBattery) else { return }
        case .low: guard Prefs.bool(Prefs.showLowBattery) else { return }
        case .charged: guard Prefs.bool(Prefs.showCharged) else { return }
        }
        model.show(.battery(level: level, event))
        if event == .low, Prefs.bool(Prefs.lowBatterySound) { NSSound(named: "Basso")?.play() }
    }

    /// Beside a real notch the collapsed view has no room for the song, so a
    /// new song shows its title under the notch for a moment. Elsewhere the
    /// title is already in the collapsed notch.
    private func peekTrack(_ title: String) {
        guard model.hasPhysicalNotch, Prefs.bool(Prefs.showMedia), Prefs.bool(Prefs.showTrackChange),
              model.alerts.isEmpty, !model.expanded else { return }
        peekWork?.cancel()
        model.peekTitle = title
        peekWork = schedule(after: max(1, Prefs.double(Prefs.trackDuration))) { [weak self] in
            self?.peekWork = nil
            self?.model.peekTitle = nil
        }
    }

    /// Paused music stays in the notch (or, if the user prefers, for a moment).
    private func updateMediaVisibility(playing: Bool) {
        mediaIdleWork?.cancel()
        mediaIdleWork = nil
        guard Prefs.bool(Prefs.showMedia) else { return setMediaVisible(false) }
        if playing { return setMediaVisible(true) }
        if Prefs.bool(Prefs.keepPaused) { return setMediaVisible(media.hasTrack) }
        guard model.mediaVisible else { return }
        mediaIdleWork = schedule(after: Prefs.double(Prefs.mediaIdle)) { [weak self] in
            self?.setMediaVisible(false)
        }
    }

    private func setMediaVisible(_ visible: Bool) {
        if model.mediaVisible != visible { model.mediaVisible = visible }
    }

    private func noteThread(_ note: Notification, state: AgentSession.State) {
        let info = note.userInfo ?? [:]
        let source = info["source"] as? String ?? ""
        let session = info["session"] as? String ?? ""
        let folder = info["folder"] as? String ?? "", prompt = info["prompt"] as? String ?? ""
        // Looking up a new thread's title reads the Claude app's records, which
        // can take a while: never on the main thread, so notices show at once.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let title = source == "claude" ? ClaudeSessions.entry(for: session)?.title ?? "" : ""
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.note(source: source, session: session, state: state,
                                folder: folder, prompt: prompt, title: title)
                if state == .done, case .done = self.model.hud, self.model.doneThread.isEmpty {
                    self.model.doneThread = title.isEmpty
                        ? self.model.localThreads.first { $0.source == source && $0.session == session }?.title ?? ""
                        : title
                }
            }
        }
    }

    private var inMissionControl = false

    private func checkMissionControl() {
        var now = false
        if Prefs.bool(Prefs.hideInMissionControl) {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            now = list.contains { window in
                let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
                return window[kCGWindowOwnerName as String] as? String == "WindowManager"
                    && window[kCGWindowLayer as String] as? Int == 19
                    && (bounds["Width"] ?? 0) >= 600
            }
        }
        guard now != inMissionControl else { return }
        inMissionControl = now
        updatePanelVisibility()
    }

    /// Hidden while the screen is recorded or shared, and in Mission Control.
    /// It fades out and back in rather than blinking away.
    private var panelHidden = false

    private func updatePanelVisibility() {
        let hide = capture.capturing || inMissionControl || inGame
        guard hide != panelHidden else { return }
        panelHidden = hide
        if hide {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.panelHidden else { return }
                self.panel.orderOut(nil)
            })
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Whether a followed agent is open.
    @objc private func updateAgentApps() {
        let ids = Set(AgentKind.allCases.filter { Prefs.follows($0.rawValue) }.flatMap(\.appIDs))
        let running = NSWorkspace.shared.runningApplications.contains { ids.contains($0.bundleIdentifier ?? "") }
        if model.agentAppRunning != running { model.agentAppRunning = running }
    }

    /// Reads the apps' recent threads off the main thread.
    private func refreshRecent() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let recent = RecentThreads.load()
            DispatchQueue.main.async {
                guard let self, self.model.recent != recent else { return }
                self.model.recent = recent
            }
        }
    }

    private func publishAgents() {
        sync.publish(alerts: model.alerts, threads: model.localThreads)
    }

    func applicationWillTerminate(_ notification: Notification) {
        sync.publish(alerts: [], threads: [], force: true)
        sync.flush()
    }

    /// A finished turn shows for a moment, unless something more pressing is up.
    @objc private func agentFinished(_ note: Notification) {
        guard let source = note.userInfo?["source"] as? String else { return }
        noteThread(note, state: .done)
        guard Prefs.follows(source), Prefs.bool(Prefs.showAgents), Prefs.bool(Prefs.showAgentDone), model.alerts.isEmpty else { return }
        let session = note.userInfo?["session"] as? String ?? ""
        model.doneThread = model.localThreads.first { $0.source == source && $0.session == session }?.title ?? ""
        model.show(.done(AgentBridge.displayName(for: source)))
        if Prefs.bool(Prefs.doneSound) { playAgentSound() }
    }

    @objc private func agentCleared(_ note: Notification) {
        guard let source = note.userInfo?["source"] as? String else { return }
        let session = note.userInfo?["session"] as? String ?? ""
        model.resolve(source: source, session: session)
        // A prompt sent or a tool finished: the agent is at work.
        noteThread(note, state: .working)
    }

    /// Codex has no "carried on" hook, so switching to its app counts as resolving.
    /// A game is in front: Nook stays out of its way.
    private var inGame = false

    private func updateGame(_ app: NSRunningApplication?) {
        let now = Prefs.bool(Prefs.hideInGames) && app.map(Self.isGame) == true
        guard now != inGame else { return }
        inGame = now
        updatePanelVisibility()
    }

    /// A game says so in its Info.plist (the Games category or one of its
    /// subcategories), or was installed by Steam.
    private static func isGame(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL else { return false }
        if url.path.contains("/steamapps/") { return true }
        let category = Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String ?? ""
        return category.hasPrefix("public.app-category.") && category.hasSuffix("games")
    }

    @objc private func appActivated(_ note: Notification) {
        let front = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        updateGame(front)
        guard let app = front, let id = app.bundleIdentifier else { return }
        for alert in model.alerts where alert.host.isEmpty && alert.source == "codex" && alert.bundleIDs.contains(id) {
            model.dismiss(alert)
        }
    }

    @objc private func agentNotified(_ note: Notification) {
        noteThread(note, state: .waiting)
        guard Prefs.bool(Prefs.showAgents), let alert = AgentBridge.alert(from: note),
              Prefs.follows(alert.source) else { return }
        model.add(alert)
        if Prefs.bool(Prefs.agentSound) { playAgentSound() }
    }

    private func playAgentSound() { NSSound(named: Prefs.string(Prefs.agentSoundName))?.play() }

    // MARK: Mouse

    private func mouseMoved() {
        guard let screen, !capture.capturing, !Debug.startExpanded, !Debug.hoverMusic else { return }
        let inside = model.hitRect(on: screen).contains(NSEvent.mouseLocation)
        // Outside the notch the window ignores the mouse, so clicks reach whatever is below.
        panel.ignoresMouseEvents = !inside
        if model.hovering != inside { model.hovering = inside }

        if inside {
            closeWork?.cancel()
            closeWork = nil
            // With an alert waiting, hovering opens the thread list, not the player.
            guard !model.expanded, Prefs.bool(Prefs.openOnHover) else { return }
            // Only the pointer up in the menu-bar strip opens it, so passing
            // just below the notch does not. The left half opens the player,
            // the right half the agent threads.
            let target = model.hoverTarget(at: NSEvent.mouseLocation, on: screen)
            // On a notch the music side only names the song (a click opens the
            // player); the agents side opens the thread list.
            // Below the notch row, over the list of players, the pointer may go
            // anywhere (the pause buttons sit on the right) without losing it.
            let overSources = (model.showsSources || model.showsHoverControls)
                && NSEvent.mouseLocation.y < screen.frame.maxY - model.baseSize.height
            let musicSide = model.hoverTitleOnly && model.alerts.isEmpty
                && (overSources || (target ?? (NSEvent.mouseLocation.x < screen.frame.midX ? .player : .agents)) == .player)
            if model.hoveringMusic != musicSide { model.hoveringMusic = musicSide }
            guard let target, !(musicSide && target == .player) else {
                openWork?.cancel()
                openWork = nil
                return
            }
            guard openWork == nil || openTarget != target else { return }
            openWork?.cancel()
            openTarget = target
            openWork = schedule(after: Prefs.double(Prefs.openDelay)) { [weak self] in
                self?.openWork = nil
                self?.model.panel = target
                self?.model.expanded = true
            }
        } else {
            openWork?.cancel()
            openWork = nil
            if model.hoveringMusic { model.hoveringMusic = false }
            guard model.expanded, closeWork == nil else { return }
            closeWork = schedule(after: Prefs.double(Prefs.closeDelay)) { [weak self] in
                self?.closeWork = nil
                self?.model.expanded = false
            }
        }
    }

    private func schedule(after delay: Double, _ block: @escaping () -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem(block: block)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: work)
        return work
    }

    // MARK: Volume keys

    /// The tap can only start once the user has granted Accessibility, which
    /// may happen any time after launch, so this is retried on a timer.
    private func updateMediaKeyTap() {
        guard Prefs.bool(Prefs.showVolume), !mediaKeys.isRunning else { return }
        if MediaKeyTap.isTrusted {
            mediaKeys.start()
        } else if !askedForAccessibility {
            askedForAccessibility = true
            MediaKeyTap.requestTrust()
        }
    }

    /// Changes the volume itself and swallows the key, so the system overlay
    /// stays away. Returns false to let the system handle the key as usual.
    private func handleVolumeKey(_ key: MediaKeyTap.Key, isDown: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard Prefs.bool(Prefs.showVolume), volume.canSetVolume else { return false }
        guard isDown else { return true }
        // Option+Shift gives quarter steps, as it does in macOS.
        let fine = modifiers.contains(.option) && modifiers.contains(.shift)
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16
        switch key {
        case .volumeUp:
            volume.isMuted = false
            volume.volume += step
        case .volumeDown:
            volume.isMuted = false
            volume.volume -= step
        case .mute:
            volume.isMuted.toggle()
        }
        model.show(.volume(volume.volume, muted: volume.isMuted))
        return true
    }

    // MARK: Menu and settings

    /// With the Dock icon on, Nook is a regular app; clicking the icon opens settings.
    private func applyDockIcon() {
        let policy: NSApplication.ActivationPolicy = Prefs.bool(Prefs.showDockIcon) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let settingsOpen = settingsWindow?.isVisible == true
        NSApp.setActivationPolicy(policy)
        if settingsOpen {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    private func setUpMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        let main = NSMenu()
        main.addItem(appItem)
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "Nook")
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            // The content runs under the transparent title bar, so drop the safe area.
            let hosting = NSHostingView(rootView: SettingsView(state: settingsState, battery: battery))
            hosting.safeAreaRegions = []
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 500),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.contentView = hosting
            window.title = "Nook Settings"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// `Nook --settings` asks the running app to open its settings window.
let settingsRequest = Notification.Name("local.nook.settings")
if CommandLine.arguments.dropFirst().first == "--settings" {
    DistributedNotificationCenter.default().postNotificationName(
        settingsRequest, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}
if AgentBridge.handleCommandLine(CommandLine.arguments) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

