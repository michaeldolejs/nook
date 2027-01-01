import Foundation

/// Settings keys. Everything tunable lives here in one place.
enum Prefs {
    static let openOnHover = "openOnHover"
    static let openDelay = "openDelay"
    static let closeDelay = "closeDelay"
    static let displayMode = "displayMode"          // DisplayChoice
    static let displayID = "displayID"              // for DisplayChoice.fixed
    static let displayName = "displayName"          // so it has a name while unplugged
    static let fakeNotchWidth = "fakeNotchWidth"
    static let fakeActiveWidth = "fakeActiveWidth"
    static let outline = "outline"
    static let showDockIcon = "showDockIcon"
    static let hideOnCapture = "hideOnCapture"
    static let hideDuringCalls = "hideDuringCalls"
    static let hideFromScreenshots = "hideFromScreenshots"
    static let hideInGames = "hideInGames"
    static let hideInMissionControl = "hideInMissionControl"
    static let showDuringRemoteDesktop = "showDuringRemoteDesktop"

    static let showMedia = "showMedia"
    static let anyPlayer = "anyPlayer"              // follow any player via the system Now Playing
    static let musicSource = "musicSource"          // "spotify" | "music" | "both"
    static let mediaIdle = "mediaIdle"
    static let keepPaused = "keepPaused"
    static let hoverControls = "hoverControls"
    static let showTrackChange = "showTrackChange"
    static let hoverTitleOnly = "hoverTitleOnly"
    static let showVolume = "showVolume"
    static let volumeDuration = "volumeDuration"
    static let showBattery = "showBattery"
    static let showDevice = "showDevice"
    static let deviceDuration = "deviceDuration"
    static let showFocus = "showFocus"
    static let focusDuration = "focusDuration"
    static let batteryDuration = "batteryDuration"
    static let showLowBattery = "showLowBattery"
    static let lowBatteryLevel = "lowBatteryLevel"
    static let lowBatterySound = "lowBatterySound"
    static let showCharged = "showCharged"
    static let chargedLevel = "chargedLevel"
    static let trackDuration = "trackDuration"
    static let animateWaveform = "animateWaveform"
    static let showAgents = "showAgents"
    static let agentSound = "agentSound"
    static let showAgentDone = "showAgentDone"
    static let showWorking = "showWorking"
    static let shareAcrossMacs = "shareAcrossMacs"
    static let followClaude = "followClaude"
    static let followCodex = "followCodex"
    static let followAntigravity = "followAntigravity"
    static let followOpenCode = "followOpenCode"
    static let threadLimit = "threadLimit"
    static let doneDuration = "doneDuration"
    static let doneSound = "doneSound"
    static let agentSoundName = "agentSoundName"
    static let animateAgents = "animateAgents"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            openOnHover: true,
            openDelay: 0.25,
            closeDelay: 0.35,
            displayMode: "main",
            fakeNotchWidth: 150.0,
            fakeActiveWidth: 260.0,
            outline: true,
            showDockIcon: false,
            hideOnCapture: true,
            hideDuringCalls: false,
            hideFromScreenshots: false,
            hideInGames: true,
            hideInMissionControl: true,
            showDuringRemoteDesktop: true,
            showMedia: true,
            musicSource: "spotify",
            anyPlayer: false,
            mediaIdle: 3.0,
            keepPaused: true,
            hoverControls: false,
            showTrackChange: true,
            hoverTitleOnly: true,
            showVolume: false,
            volumeDuration: 1.0,
            showBattery: true,
            showDevice: true,
            deviceDuration: 3.0,
            showFocus: false,
            focusDuration: 3.0,
            batteryDuration: 3.0,
            showLowBattery: true,
            lowBatteryLevel: 20.0,
            lowBatterySound: false,
            showCharged: true,
            chargedLevel: 100.0,
            trackDuration: 3.0,
            animateWaveform: true,
            showAgents: true,
            agentSound: false,
            showAgentDone: true,
            showWorking: true,
            shareAcrossMacs: true,
            followClaude: true,
            followCodex: true,
            followAntigravity: true,
            followOpenCode: true,
            threadLimit: 12.0,
            doneDuration: 3.0,
            doneSound: false,
            agentSoundName: "Glass",
            animateAgents: true,
        ])
    }

    /// Whether the user wants to see this agent at all.
    static func follows(_ source: String) -> Bool { AgentKind(rawValue: source).map { bool($0.followKey) } ?? true }

    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static func double(_ key: String) -> Double { UserDefaults.standard.double(forKey: key) }
    static func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }
}
