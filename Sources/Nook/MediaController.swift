import AppKit

/// What is playing in Spotify or Music, and optionally in any other player.
/// Spotify and Music: changes arrive through their distributed notifications;
/// control and artwork use AppleScript. Any other player (browsers, Tidal,
/// SoundCloud…): the system's Now Playing, read by `NowPlayingStream`.
final class MediaController: ObservableObject {
    enum Source: String {
        case spotify = "Spotify"
        case music = "Music"
        /// Any other player, through the system's Now Playing.
        case system = "System"

        var bundleID: String {
            switch self {
            case .spotify: return "com.spotify.client"
            case .music: return "com.apple.Music"
            case .system: return ""
            }
        }
        var notification: Notification.Name {
            Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
        }
        /// Whether the user wants this app followed at all.
        var isEnabled: Bool {
            if self == .system { return Prefs.bool(Prefs.anyPlayer) }
            let choice = Prefs.string(Prefs.musicSource)
            return choice == "both" || choice == (self == .spotify ? "spotify" : "music")
        }
        init?(bundle: String) {
            switch bundle {
            case "com.spotify.client": self = .spotify
            case "com.apple.Music": self = .music
            default: return nil
            }
        }

        var isRunning: Bool {
            self == .system || !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }
    }

    @Published var title = ""
    @Published var artist = ""
    @Published var isPlaying = false
    @Published var artwork: NSImage?
    @Published var source: Source?
    /// Every player the system knows of that is playing right now (with the
    /// "other players" option on), so they can be paused one by one.
    @Published var playingElsewhere: [Player] = []

    struct Player: Identifiable, Equatable {
        let bundle: String
        let app: String
        let title: String
        let artist: String
        var id: String { bundle }
    }
    /// Track length in seconds, and the last known position with the time it was valid.
    @Published var duration: Double = 0
    @Published private var anchorPosition: Double = 0
    @Published private var anchorDate = Date()

    var hasTrack: Bool { !title.isEmpty }

    private let queue = DispatchQueue(label: "nook.media.script")
    private var artworkKey = ""
    private let system = NowPlayingStream()
    /// The app behind the system's Now Playing (its parent app for a web player).
    private var systemApp = ""
    private var systemIdentity = ""
    /// The player shown, so commands go to it and not to whatever macOS picks.
    private var systemPlayer = ""

    func start() {
        for src in [Source.spotify, .music] {
            DistributedNotificationCenter.default().addObserver(
                forName: src.notification, object: nil, queue: .main
            ) { [weak self] note in
                self?.handle(note.userInfo ?? [:], from: src)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let src = self.source, src != .system,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == src.bundleID else { return }
            self.clear()
        }
        // Re-read when the chosen source changes in settings.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.updateSystemStream()
            let choice = Prefs.string(Prefs.musicSource)
            guard choice != self.lastSourceChoice else { return }
            self.lastSourceChoice = choice
            if let current = self.source, !current.isEnabled { self.clear() }
            // The reader only reports changes; a fresh one reports the player now.
            if Source.system.isEnabled { self.system.stop(); self.system.start() }
            self.refresh()
        }
        lastSourceChoice = Prefs.string(Prefs.musicSource)
        system.onUpdate = { [weak self] info in self?.handleSystem(info) }
        updateSystemStream()
        refresh()
    }

    private func updateSystemStream() {
        if Source.system.isEnabled { system.start() } else {
            system.stop()
            if source == .system { clear() }
        }
    }

    private var lastSourceChoice = ""

    func position(at date: Date) -> Double {
        let elapsed = isPlaying ? date.timeIntervalSince(anchorDate) : 0
        return min(max(0, anchorPosition + elapsed), max(duration, 0))
    }

    func seek(to seconds: Double) {
        guard let src = source, src.isRunning, duration > 0 else { return }
        let target = min(max(0, seconds), duration)
        setPosition(target)
        if src == .system { return system.send("seek:\(target)", to: systemPlayer) }
        run("tell application \"\(src.rawValue)\" to set player position to \(Int(target))") { _ in }
    }

    private func setPosition(_ seconds: Double) {
        anchorPosition = seconds
        anchorDate = Date()
    }

    private func queryPosition(_ src: Source) {
        run("tell application \"\(src.rawValue)\" to return player position") { [weak self] out in
            guard let self, self.source == src,
                  let value = Double((out ?? "").replacingOccurrences(of: ",", with: ".")) else { return }
            self.setPosition(value)
        }
    }

    // MARK: Control

    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }

    func openSourceApp() {
        guard let src = source,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: src == .system ? systemApp : src.bundleID)
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func command(_ cmd: String) {
        guard let src = source, src.isRunning else { return }
        if src == .system {
            return system.send(cmd == "playpause" ? "toggle" : cmd == "next track" ? "next" : "previous", to: systemPlayer)
        }
        run("tell application \"\(src.rawValue)\" to \(cmd)") { _ in }
    }

    // MARK: State

    private func handle(_ info: [AnyHashable: Any], from src: Source) {
        guard src.isEnabled else { return }
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" {
            if source == src { clear() }
            return
        }
        let playing = state == "Playing"
        // A paused player does not take over from one that is playing.
        if !playing, let current = source, current != src, isPlaying { return }

        source = src
        isPlaying = playing
        // Spotify sends the length as "Duration", Music as "Total Time", both in milliseconds.
        let millis = (info["Duration"] as? NSNumber ?? info["Total Time"] as? NSNumber)?.doubleValue ?? 0
        if millis > 0 { duration = millis / 1000 }
        setPosition(position(at: Date()))
        queryPosition(src)
        title = info["Name"] as? String ?? ""
        artist = info["Artist"] as? String ?? ""
        loadArtwork(for: src, key: "\(src.rawValue)|\(title)|\(artist)|\(info["Album"] as? String ?? "")")
    }

    /// Pauses one player, by its bundle identifier.
    func pause(_ player: Player) {
        if player.bundle == Source.spotify.bundleID || player.bundle == Source.music.bundleID,
           let native = Source(bundle: player.bundle), native.isRunning {
            run("tell application \"\(native.rawValue)\" to pause") { _ in }
        } else {
            system.send("pause", to: player.bundle)
        }
        playingElsewhere.removeAll { $0 == player }
    }

    /// A line from the system's Now Playing: every player it knows of.
    /// Spotify and Music keep their own, richer connection while followed.
    private func handleSystem(_ line: [String: Any]) {
        let players = line["players"] as? [[String: Any]] ?? []
        playingElsewhere = players.compactMap { p in
            guard (p["playing"] as? NSNumber)?.boolValue == true, let bundle = p["bundle"] as? String else { return nil }
            let parent = p["parent"] as? String ?? ""
            return Player(bundle: bundle, app: Self.appName(parent.isEmpty ? bundle : parent),
                          title: p["title"] as? String ?? "", artist: p["artist"] as? String ?? "")
        }
        let others = players.filter { p in
            let app = p["bundle"] as? String ?? ""
            return !((app == Source.spotify.bundleID && Source.spotify.isEnabled)
                     || (app == Source.music.bundleID && Source.music.isEnabled))
        }
        // The one to show: a playing one, else the one already shown, else any.
        let shown = others.first { ($0["playing"] as? NSNumber)?.boolValue == true }
            ?? others.first { source == .system && "\($0["bundle"] ?? "")|\($0["title"] ?? "")|\($0["artist"] ?? "")|\($0["album"] ?? "")" == systemIdentity }
            ?? others.first
        guard let info = shown else {
            if source == .system { clear() }
            return
        }
        let app = info["bundle"] as? String ?? ""
        let name = info["title"] as? String ?? ""
        let playing = (info["playing"] as? NSNumber)?.boolValue ?? false
        // A paused player does not take over from one that is playing, nor
        // from Spotify or Music shown paused.
        if !playing, let current = source, current != .system { return }
        source = .system
        systemPlayer = app
        let parent = info["parent"] as? String ?? ""
        systemApp = parent.isEmpty ? app : parent
        isPlaying = playing
        title = name
        artist = info["artist"] as? String ?? ""
        duration = (info["duration"] as? NSNumber)?.doubleValue ?? 0
        setPosition((info["elapsed"] as? NSNumber)?.doubleValue ?? 0)
        let identity = "\(app)|\(name)|\(artist)|\(info["album"] as? String ?? "")"
        if let encoded = info["artwork"] as? String, let data = Data(base64Encoded: encoded) {
            artwork = NSImage(data: data)
        } else if identity != systemIdentity {
            artwork = nil
        }
        systemIdentity = identity
        artworkKey = ""
    }

    private static func appName(_ bundle: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func clear() {
        title = ""
        artist = ""
        isPlaying = false
        artwork = nil
        source = nil
        artworkKey = ""
        systemIdentity = ""
        duration = 0
        setPosition(0)
    }

    /// One-off load at launch, only from apps that are already running.
    private func refresh() {
        for src in [Source.spotify, .music] where src.isEnabled && src.isRunning {
            let script = """
            tell application "\(src.rawValue)"
                if player state is stopped then return ""
                return (name of current track) & tab & (artist of current track) & tab & (album of current track) & tab & (player state as string) & tab & (duration of current track)
            end tell
            """
            run(script) { [weak self] out in
                guard let self, let out, !out.isEmpty else { return }
                let parts = out.components(separatedBy: "\t")
                guard parts.count >= 4 else { return }
                self.handle([
                    "Name": parts[0], "Artist": parts[1], "Album": parts[2],
                    "Player State": parts[3] == "playing" ? "Playing" : "Paused",
                    "Duration": NSNumber(value: Self.millis(parts.count > 4 ? parts[4] : "", from: src)),
                ], from: src)
            }
        }
    }

    /// Spotify returns the length in milliseconds, Music in seconds.
    private static func millis(_ text: String, from src: Source) -> Double {
        let value = Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
        return src == .spotify ? value : value * 1000
    }

    // MARK: Artwork

    private func loadArtwork(for src: Source, key: String) {
        guard key != artworkKey else { return }
        artworkKey = key
        switch src {
        case .system:
            break  // The cover comes with the Now Playing line.
        case .spotify:
            run("tell application \"Spotify\" to return artwork url of current track") { [weak self] out in
                guard let self, let out, let url = URL(string: out) else { return }
                URLSession.shared.dataTask(with: url) { data, _, _ in
                    guard let data, let image = NSImage(data: data) else { return }
                    DispatchQueue.main.async { if self.artworkKey == key { self.artwork = image } }
                }.resume()
            }
        case .music:
            let path = NSTemporaryDirectory() + "nook-artwork"
            let script = """
            tell application "Music"
                if (count of artworks of current track) is 0 then return ""
                set d to raw data of artwork 1 of current track
            end tell
            set f to open for access POSIX file "\(path)" with write permission
            set eof f to 0
            write d to f
            close access f
            return "ok"
            """
            run(script) { [weak self] out in
                guard let self, self.artworkKey == key else { return }
                self.artwork = out == "ok" ? NSImage(contentsOfFile: path) : nil
            }
        }
    }

    // MARK: AppleScript

    private func run(_ script: String, completion: @escaping (String?) -> Void) {
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do { try process.run() } catch {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = process.terminationStatus == 0
            DispatchQueue.main.async { completion(ok ? out : nil) }
        }
    }
}

/// Runs the Now Playing reader: /usr/bin/perl loading NookNowPlaying.dylib
/// (the system only lets Apple-signed processes read Now Playing). It prints
/// one JSON line per change; commands go through a short second run.
final class NowPlayingStream {
    var onUpdate: (([String: Any]) -> Void)?
    private var process: Process?
    private var buffer = Data()
    private var wanted = false

    private static let library = Bundle.main.url(forResource: "NookNowPlaying", withExtension: "dylib")?.path
    private static let script = Bundle.main.url(forResource: "nowplaying", withExtension: "pl")?.path

    func start() {
        wanted = true
        guard process == nil, let library = Self.library, let script = Self.script else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script, library, "nook_stream"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { self?.receive(data) }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.process = nil
                // It ended without being asked to: try again shortly.
                if self.wanted { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if self.wanted { self.start() } } }
            }
        }
        do { try process.run(); self.process = process } catch { AgentBridge.log("now playing reader failed: \(error)") }
    }

    func stop() {
        wanted = false
        process?.terminate()
        process = nil
        buffer = Data()
    }

    func send(_ command: String, to player: String = "") {
        guard let library = Self.library, let script = Self.script else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script, library, "nook_send"]
        process.environment = ["NOOK_NP_COMMAND": command, "NOOK_NP_TARGET": player]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            buffer.removeSubrange(buffer.startIndex...end)
            if let info = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { onUpdate?(info) }
        }
    }
}
