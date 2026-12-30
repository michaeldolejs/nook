import ServiceManagement
import SwiftUI

/// View state for the settings window. It lives in an object owned by the app
/// rather than in `@State`: on Command Line Tools without Xcode, `@State` is a
/// macro whose plugin is missing, so it does not compile there.
final class SettingsState: ObservableObject {
    @Published var pane: SettingsView.Pane = .general
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    var testBattery: (BatteryEvent) -> Void = { _ in }
}

struct SettingsView: View {
    @ObservedObject var state: SettingsState
    @ObservedObject var battery: BatteryMonitor
    @AppStorage(Prefs.openOnHover) private var openOnHover = true
    @AppStorage(Prefs.openDelay) private var openDelay = 0.25
    @AppStorage(Prefs.closeDelay) private var closeDelay = 0.35
    @AppStorage(Prefs.displayMode) private var displayMode = "main"
    @AppStorage(Prefs.fakeNotchWidth) private var fakeNotchWidth = 150.0
    @AppStorage(Prefs.fakeActiveWidth) private var fakeActiveWidth = 260.0
    @AppStorage(Prefs.outline) private var outline = true
    @AppStorage(Prefs.showDockIcon) private var showDockIcon = false
    @AppStorage(Prefs.hideOnCapture) private var hideOnCapture = true
    @AppStorage(Prefs.hideDuringCalls) private var hideDuringCalls = false
    @AppStorage(Prefs.hideFromScreenshots) private var hideFromScreenshots = false
    @AppStorage(Prefs.hideInMissionControl) private var hideInMissionControl = true
    @AppStorage(Prefs.showDuringRemoteDesktop) private var showDuringRemoteDesktop = true

    @AppStorage(Prefs.showMedia) private var showMedia = true
    @AppStorage(Prefs.musicSource) private var musicSource = "spotify"
    @AppStorage(Prefs.mediaIdle) private var mediaIdle = 3.0
    @AppStorage(Prefs.showTrackChange) private var showTrackChange = true
    @AppStorage(Prefs.hoverTitleOnly) private var hoverTitleOnly = true
    @AppStorage(Prefs.showVolume) private var showVolume = false
    @AppStorage(Prefs.volumeDuration) private var volumeDuration = 1.0
    @AppStorage(Prefs.showBattery) private var showBattery = true
    @AppStorage(Prefs.showDevice) private var showDevice = true
    @AppStorage(Prefs.deviceDuration) private var deviceDuration = 3.0
    @AppStorage(Prefs.batteryDuration) private var batteryDuration = 3.0
    @AppStorage(Prefs.showLowBattery) private var showLowBattery = true
    @AppStorage(Prefs.lowBatteryLevel) private var lowBatteryLevel = 20.0
    @AppStorage(Prefs.lowBatterySound) private var lowBatterySound = false
    @AppStorage(Prefs.showCharged) private var showCharged = true
    @AppStorage(Prefs.chargedLevel) private var chargedLevel = 100.0
    @AppStorage(Prefs.trackDuration) private var trackDuration = 3.0
    @AppStorage(Prefs.animateWaveform) private var animateWaveform = true
    @AppStorage(Prefs.showAgents) private var showAgents = true
    @AppStorage(Prefs.agentSound) private var agentSound = false
    @AppStorage(Prefs.showAgentDone) private var showAgentDone = true
    @AppStorage(Prefs.showWorking) private var showWorking = true
    @AppStorage(Prefs.shareAcrossMacs) private var shareAcrossMacs = true
    @AppStorage(Prefs.followClaude) private var followClaude = true
    @AppStorage(Prefs.followCodex) private var followCodex = true
    @AppStorage(Prefs.followAntigravity) private var followAntigravity = true
    @AppStorage(Prefs.followOpenCode) private var followOpenCode = true
    @AppStorage(Prefs.threadLimit) private var threadLimit = 12.0
    @AppStorage(Prefs.doneDuration) private var doneDuration = 3.0
    @AppStorage(Prefs.doneSound) private var doneSound = false
    @AppStorage(Prefs.agentSoundName) private var agentSoundName = "Glass"
    @AppStorage(Prefs.animateAgents) private var animateAgents = true

    /// Sidebar entries, each with its own tile colour.
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case hiding = "Hiding"
        case sound = "Sound & Devices"
        case battery = "Battery"
        case playing = "Now Playing"
        case agents = "Agents"

        var id: String { rawValue }
        var title: String { rawValue }
        var symbol: String {
            switch self {
            case .general: return "gearshape.fill"
            case .hiding: return "eye.slash.fill"
            case .sound: return "speaker.wave.2.fill"
            case .battery: return "battery.100percent"
            case .playing: return "play.fill"
            case .agents: return "sparkle"
            }
        }
        var color: Color {
            switch self {
            case .general: return .gray
            case .hiding: return .blue
            case .sound: return .purple
            case .battery: return .green
            case .playing: return .pink
            case .agents: return .orange
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Tile(pane: state.pane, size: 26)
                    Text(state.pane.title).font(.system(size: 17, weight: .semibold))
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 2)

                Group {
                    switch state.pane {
                    case .general: general
                    case .hiding: hiding
                    case .sound: sound
                    case .battery: batteryPane
                    case .playing: playing
                    case .agents: agents
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 680, height: 500)
        .background(.regularMaterial)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Pane.allCases) { item in
                Button { state.pane = item } label: {
                    HStack(spacing: 9) {
                        Tile(pane: item, size: 22)
                        Text(item.title).font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(state.pane == item ? 0.1 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
            Spacer()
            Text(verbatim: "Nook 0.1")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 8)
        }
        .padding(.horizontal, 10)
        .padding(.top, 46)
        .padding(.bottom, 14)
        .frame(width: 190)
    }

    private struct Tile: View {
        let pane: Pane
        let size: CGFloat

        var body: some View {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(pane.color.gradient)
                .frame(width: size, height: size)
                .overlay(Image(systemName: pane.symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white))
        }
    }

    private var general: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $state.launchAtLogin)
                    .onChange(of: state.launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            state.launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle("Show icon in Dock", isOn: $showDockIcon)
                Picker("Display on", selection: $displayMode) {
                    Text("Main display").tag("main")
                    Text("Display with notch").tag("notch")
                }
                Toggle("Contrast outline", isOn: $outline)
            }
            Section("Opening") {
                Toggle("Open on hover", isOn: $openOnHover)
                if openOnHover {
                    slider("Open delay", value: $openDelay, range: 0...1, unit: "s")
                }
                slider("Close delay", value: $closeDelay, range: 0.1...1.5, unit: "s")
            }
            Section("Displays without a notch") {
                slider("Idle width", value: $fakeNotchWidth, range: 100...260, unit: "pt", digits: 0)
                slider("Active width", value: $fakeActiveWidth, range: 180...420, unit: "pt", digits: 0)
            }
        }
    }

    private var hiding: some View {
        Form {
            Section {
                Toggle("Hide in Mission Control", isOn: $hideInMissionControl)
                Toggle("Hide from screenshots", isOn: $hideFromScreenshots)
            }
            Section {
                Toggle("Hide while sharing or recording", isOn: $hideOnCapture)
                if hideOnCapture {
                    Toggle("Also hide during calls without sharing", isOn: $hideDuringCalls)
                    Toggle("Keep showing during Chrome Remote Desktop", isOn: $showDuringRemoteDesktop)
                }
            } header: {
                Text("Screen sharing and recording")
            } footer: {
                Text("While the microphone is on, the system cannot tell a call with sharing from one without. The second option therefore hides Nook during every call.")
            }
        }
    }

    private var sound: some View {
        Form {
            Section {
                Toggle("Show volume changes", isOn: $showVolume)
                if showVolume {
                    slider("Show for", value: $volumeDuration, range: 0.5...4, unit: "s", digits: 1)
                }
                if showVolume && !MediaKeyTap.isTrusted {
                    LabeledContent("Accessibility permission needed to replace the system overlay") {
                        Button("Open Settings") {
                            MediaKeyTap.requestTrust()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            } header: {
                Text("Volume")
            } footer: {
                Text("With this on, Nook handles the volume keys itself and the system volume overlay stays hidden.")
            }
            Section("Headphones and speakers") {
                Toggle("Show when the audio output changes", isOn: $showDevice)
                if showDevice {
                    slider("Show for", value: $deviceDuration, range: 1...8, unit: "s", digits: 1)
                }
            }
        }
    }

    private var batteryPane: some View {
        Form {
            Section {
                LabeledContent("Now") {
                    Text(battery.hasBattery
                         ? percentText(battery.level) + " · " + (battery.isPluggedIn ? (battery.isCharging ? "Charging" : "Plugged in") : "On battery")
                         : "This Mac has no battery")
                }
            }
            Section("Charger") {
                Toggle("Show when connected or disconnected", isOn: $showBattery)
                Toggle("Show when charged", isOn: $showCharged)
                if showCharged {
                    slider("Charged means", value: $chargedLevel, range: 50...100, unit: "%", digits: 0, step: 5)
                }
            }
            Section("Low battery") {
                Toggle("Warn when the battery is low", isOn: $showLowBattery)
                if showLowBattery {
                    slider("Low means", value: $lowBatteryLevel, range: 5...50, unit: "%", digits: 0, step: 5)
                    Toggle("Play sound", isOn: $lowBatterySound)
                }
            }
            Section {
                slider("Show for", value: $batteryDuration, range: 1...8, unit: "s", digits: 1)
                LabeledContent("Test") {
                    HStack {
                        Button("Charger") { state.testBattery(.connected) }
                        Button("Charged") { state.testBattery(.charged) }
                        Button("Low battery") { state.testBattery(.low) }
                    }
                }
            }
        }
    }

    private var playing: some View {
        Form {
            Section {
                Picker("Source", selection: $musicSource) {
                    Text(verbatim: "Spotify").tag("spotify")
                    Text("Music").tag("music")
                    Text("Spotify and Music").tag("both")
                }
                Toggle("Show what is playing when collapsed", isOn: $showMedia)
                if showMedia {
                    slider("Hide after pausing for", value: $mediaIdle, range: 0...30, unit: "s", digits: 0)
                    Toggle("Show a new song’s title under the notch", isOn: $showTrackChange)
                    if showTrackChange {
                        slider("Show the title for", value: $trackDuration, range: 1...8, unit: "s", digits: 1)
                    }
                }
                Toggle("Animate the waveform", isOn: $animateWaveform)
                Toggle("Hovering only shows the song; a click opens the player", isOn: $hoverTitleOnly)
            } footer: {
                Text("Nook only follows the chosen music app. Video in a browser, Netflix, YouTube or any other player never appears.")
            }
        }
    }

    private var agents: some View {
        Form {
            Section {
                Toggle("Claude", isOn: $followClaude)
                Toggle("Codex", isOn: $followCodex)
                Toggle("Antigravity", isOn: $followAntigravity)
                Toggle("OpenCode", isOn: $followOpenCode)
            } header: {
                Text("Follow")
            }
            Section("Threads") {
                Toggle("Show while they are working", isOn: $showWorking)
                if showWorking {
                    Toggle("Pulse the icon while working", isOn: $animateAgents)
                    slider("Threads in the list", value: $threadLimit, range: 3...20, unit: "", digits: 0, step: 1)
                }
            }
            Section {
                Toggle("Show when one needs something", isOn: $showAgents)
                if showAgents {
                    Toggle("Play sound", isOn: $agentSound)
                    Toggle("Briefly show when one finishes", isOn: $showAgentDone)
                    if showAgentDone {
                        slider("Show for", value: $doneDuration, range: 1...8, unit: "s", digits: 1)
                        Toggle("Play sound when finished", isOn: $doneSound)
                    }
                    if agentSound || (showAgentDone && doneSound) {
                        Picker("Sound", selection: $agentSoundName) {
                            ForEach(Self.sounds, id: \.self) { Text(verbatim: $0).tag($0) }
                        }
                        .onChange(of: agentSoundName) { _, name in NSSound(named: name)?.play() }
                    }
                }
                // Sharing goes through the project folder, which a downloaded copy does not have.
                if ProjectFolder.url != nil {
                    Toggle("Share alerts between Macs through the project folder", isOn: $shareAcrossMacs)
                }
            } header: {
                Text("Alerts")
            } footer: {
                Text("An alert takes the place of music in the notch and stays until it is resolved: the agent carries on, you click the alert, or you dismiss it. Alerts are sent by hooks, see hooks/README.md in the project folder. Antigravity only reports when it works and when it finishes, not when it needs you.")
            }
            Section {
                Button("Send a test alert") {
                    DistributedNotificationCenter.default().postNotificationName(
                        AgentBridge.notification, object: nil,
                        userInfo: ["source": "claude", "message": "Test alert"],
                        deliverImmediately: true)
                }
            }
        }
    }

    /// The system's alert sounds.
    private static let sounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
                                 "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    /// With a `step` the value snaps to it; the system's own stepped slider would draw tick marks.
    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String,
                        digits: Int = 2, step: Double? = nil) -> some View {
        let snapped = Binding<Double>(
            get: { value.wrappedValue },
            set: { new in
                let next = step.map { (new / $0).rounded() * $0 } ?? new
                if next != value.wrappedValue { value.wrappedValue = next }
            })
        return LabeledContent(title) {
            HStack {
                Slider(value: snapped, in: range)
                    .controlSize(.small)
                Text(verbatim: value.wrappedValue.formatted(.number.precision(.fractionLength(digits))) + " " + unit)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            .frame(width: 200)
        }
    }
}
