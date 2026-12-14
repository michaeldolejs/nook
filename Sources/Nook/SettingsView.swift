import ServiceManagement
import SwiftUI

/// View state for the settings window. It lives in an object owned by the app
/// rather than in `@State`: on Command Line Tools without Xcode, `@State` is a
/// macro whose plugin is missing, so it does not compile there.
final class SettingsState: ObservableObject {
    @Published var pane: SettingsView.Pane = .general
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
}

struct SettingsView: View {
    @ObservedObject var state: SettingsState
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
    @AppStorage(Prefs.noticeDuration) private var noticeDuration = 3.0
    @AppStorage(Prefs.showAgents) private var showAgents = true
    @AppStorage(Prefs.agentSound) private var agentSound = false
    @AppStorage(Prefs.showAgentDone) private var showAgentDone = true
    @AppStorage(Prefs.showWorking) private var showWorking = true
    @AppStorage(Prefs.shareAcrossMacs) private var shareAcrossMacs = true



    /// Sidebar entries, each with its own tile colour.
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case notifications = "Notifications"
        case playing = "Now Playing"
        case agents = "Claude & Codex"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return L("General", "Obecné")
            case .notifications: return L("Notifications", "Oznámení")
            case .playing: return L("Now Playing", "Právě hraje")
            case .agents: return "Claude & Codex"
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape.fill"
            case .notifications: return "bell.fill"
            case .playing: return "play.fill"
            case .agents: return "sparkle"
            }
        }
        var color: Color {
            switch self {
            case .general: return .gray
            case .notifications: return .purple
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
                    case .notifications: notices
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
                Toggle(L("Launch at login", "Spouštět po přihlášení"), isOn: $state.launchAtLogin)
                    .onChange(of: state.launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            state.launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle(L("Show icon in Dock", "Zobrazit ikonu v Docku"), isOn: $showDockIcon)
                Picker(L("Display on", "Zobrazit na"), selection: $displayMode) {
                    Text(L("Main display", "Hlavním monitoru")).tag("main")
                    Text(L("Display with notch", "Monitoru s výřezem")).tag("notch")
                }
                Toggle(L("Contrast outline", "Kontrastní obrys"), isOn: $outline)
            }
            Section(L("Opening", "Otevírání")) {
                Toggle(L("Open on hover", "Otevřít při najetí myší"), isOn: $openOnHover)
                if openOnHover {
                    slider(L("Open delay", "Prodleva otevření"), value: $openDelay, range: 0...1, unit: L("s", "s"))
                }
                slider(L("Close delay", "Prodleva zavření"), value: $closeDelay, range: 0.1...1.5, unit: L("s", "s"))
            }
            Section(L("Displays without a notch", "Monitory bez výřezu")) {
                slider(L("Idle width", "Šířka v klidu"), value: $fakeNotchWidth, range: 100...260, unit: L("pt", "pt"), digits: 0)
                slider(L("Active width", "Šířka při aktivitě"), value: $fakeActiveWidth, range: 180...420, unit: L("pt", "pt"), digits: 0)
            }
            Section {
                Toggle(L("Hide while sharing or recording", "Skrýt při sdílení nebo nahrávání"), isOn: $hideOnCapture)
                if hideOnCapture {
                    Toggle(L("Also hide during calls without sharing", "Skrýt i při hovorech bez sdílení"), isOn: $hideDuringCalls)
                    Toggle(L("Keep showing during Chrome Remote Desktop", "Zobrazovat i při Vzdálené ploše Chrome"), isOn: $showDuringRemoteDesktop)
                }
                Toggle(L("Hide from screenshots", "Skrýt na snímcích obrazovky"), isOn: $hideFromScreenshots)
                Toggle(L("Hide in Mission Control", "Skrýt v Mission Control"), isOn: $hideInMissionControl)
            } header: {
                Text(L("Screen capture", "Záznam obrazovky"))
            } footer: {
                Text(L("While the microphone is on, the system cannot tell a call with sharing from one without. The second option therefore hides Nook during every call.", "Když je zapnutý mikrofon, systém nerozliší hovor se sdílením od hovoru bez něj. Druhá volba proto skryje Nook při každém hovoru."))
            }
        }
    }

    private var notices: some View {
        Form {
            Section {
                Toggle(L("Show volume changes", "Zobrazit změny hlasitosti"), isOn: $showVolume)
                slider(L("Duration", "Doba zobrazení"), value: $volumeDuration, range: 0.5...4, unit: L("s", "s"), digits: 1)
                if showVolume && !MediaKeyTap.isTrusted {
                    LabeledContent(L("Accessibility permission needed to replace the system overlay", "K nahrazení systémového ukazatele je potřeba oprávnění Zpřístupnění")) {
                        Button(L("Open Settings", "Otevřít Nastavení")) {
                            MediaKeyTap.requestTrust()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            } header: {
                Text(L("Sound", "Zvuk"))
            } footer: {
                Text(L("With this on, Nook handles the volume keys itself and the system volume overlay stays hidden.", "Když je tohle zapnuté, Nook obsluhuje klávesy hlasitosti sám a systémový ukazatel hlasitosti se neukáže."))
            }
            Section(L("Battery and devices", "Baterie a zařízení")) {
                Toggle(L("Charger connected and disconnected", "Připojení a odpojení nabíječky"), isOn: $showBattery)
                Toggle(L("Audio output changes (headphones)", "Změna zvukového výstupu (sluchátka)"), isOn: $showDevice)
                slider(L("Duration", "Doba zobrazení"), value: $noticeDuration, range: 1...8, unit: L("s", "s"), digits: 1)
            }
        }
    }

    private var playing: some View {
        Form {
            Section {
                Picker(L("Source", "Zdroj"), selection: $musicSource) {
                    Text(verbatim: "Spotify").tag("spotify")
                    Text(L("Music", "Hudba")).tag("music")
                    Text(L("Spotify and Music", "Spotify a Hudba")).tag("both")
                }
                Toggle(L("Show what is playing when collapsed", "Ukazovat, co hraje, i ve sbaleném stavu"), isOn: $showMedia)
                slider(L("Hide after pausing for", "Skrýt po pozastavení za"), value: $mediaIdle, range: 0...30, unit: L("s", "s"), digits: 0)
                Toggle(L("Show a new song’s title under the notch", "Ukázat název nové skladby pod výřezem"), isOn: $showTrackChange)
                Toggle(L("On a notch, hovering shows only the song’s title (a click opens the player)", "U výřezu ukáže najetí myší jen název skladby (kliknutí otevře přehrávač)"), isOn: $hoverTitleOnly)
            } footer: {
                Text(L("Nook only follows the chosen music app. Video in a browser, Netflix, YouTube or any other player never appears.", "Nook sleduje jen zvolenou hudební aplikaci. Video v prohlížeči, Netflix, YouTube ani jiný přehrávač se v něm neobjeví."))
            }
        }
    }

    private var agents: some View {
        Form {
            Section {
                Toggle(L("Show when Claude or Codex needs something", "Ukázat, když Claude nebo Codex něco potřebuje"), isOn: $showAgents)
                Toggle(L("Briefly show when they finish", "Krátce ukázat, když dokončí práci"), isOn: $showAgentDone)
                Toggle(L("Show while they are working", "Ukazovat, když pracují"), isOn: $showWorking)
                Toggle(L("Share alerts with my other Mac (via Dropbox)", "Sdílet upozornění s mým druhým Macem (přes Dropbox)"), isOn: $shareAcrossMacs)
                Toggle(L("Play sound", "Přehrát zvuk"), isOn: $agentSound)
            } footer: {
                Text(L("An alert takes the place of music in the notch and stays until it is resolved: the agent carries on, you click the alert, or you dismiss it. Alerts are sent by hooks, see hooks/README.md in the project folder.", "Upozornění zabere ve výřezu místo hudby a zůstane, dokud se nevyřeší: agent pokračuje, klikneš na upozornění, nebo ho zavřeš. Upozornění posílají hooky, viz hooks/README.md ve složce projektu."))
            }
            Section {
                Button(L("Send a test alert", "Poslat zkušební upozornění")) {
                    DistributedNotificationCenter.default().postNotificationName(
                        AgentBridge.notification, object: nil,
                        userInfo: ["source": "claude", "message": L("Test alert", "Zkušební upozornění")],
                        deliverImmediately: true)
                }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String, digits: Int = 2) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range)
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
