import Foundation

/// Shares agent alerts and busy sessions between Macs through the synced
/// project folder (`state/agents-<Mac>.json`). Each Mac writes
/// only its own file and reads the others, so Dropbox never has to merge.
final class AgentSync {
    /// Alerts and the number of busy sessions on another Mac.
    var onRemote: ((_ host: String, _ alerts: [AgentAlert], _ threads: [AgentSession]) -> Void)?

    private let directory: URL?
    private let host = AgentSync.shortName(Host.current().localizedName ?? "Mac")
    private var timer: Timer?
    private var lastWritten = Data()
    private var lastAlerts = Set<[String]>()
    private var lastWriteDate = Date.distantPast
    private var knownHosts = Set<String>()
    /// Files in Dropbox can be slow to read: all file work happens here, off
    /// the main thread, and a file is read again only once it changed.
    private let queue = DispatchQueue(label: "nook.agent-sync", qos: .utility)
    private var cached: [URL: (Date, Data)] = [:]

    /// A Mac that has not written for this long is asleep or off.
    private static let staleAfter: TimeInterval = 15 * 60
    /// Every write is a Dropbox upload, so writes are spaced out: a changed alert
    /// goes out almost at once, thread changes wait, and unchanged state is
    /// repeated only often enough to stay well under `staleAfter`.
    private static let alertInterval: TimeInterval = 15
    private static let threadInterval: TimeInterval = 2 * 60
    private static let heartbeat: TimeInterval = 5 * 60
    /// Even a live Mac's alert stops counting after a while.
    private static let alertLifetime: TimeInterval = 6 * 3600

    init() {
        directory = ProjectFolder.url?.appendingPathComponent("state")
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.queue.async { self?.read() }
        }
        queue.async { [weak self] in self?.read() }
    }

    /// Writes this Mac's state when it is due (see the intervals above). A change
    /// that comes too early is picked up by a later call; the app calls this
    /// every 15 seconds. `force` writes any change right away, for quitting.
    func publish(alerts: [AgentAlert], threads: [AgentSession], force: Bool = false) {
        guard let directory else { return }
        let enabled = Prefs.bool(Prefs.shareAcrossMacs)
        let entries = enabled ? alerts.filter { $0.host.isEmpty }.map {
            ["source": $0.source, "message": $0.message, "session": $0.session,
             "created": $0.created.timeIntervalSince1970] as [String: Any]
        } : []
        let shared = enabled ? threads.filter { $0.host.isEmpty }.map {
            ["source": $0.source, "session": $0.session, "folder": $0.folder, "prompt": $0.prompt, "title": $0.title,
             "state": $0.state.rawValue, "updated": $0.updated.timeIntervalSince1970] as [String: Any]
        } : []
        let body: [String: Any] = ["alerts": entries, "threads": shared]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        let alertKeys = Set(enabled ? alerts.filter { $0.host.isEmpty }.map { [$0.source, $0.session, $0.message] } : [])
        if data == lastWritten {
            // With nothing to share the file may go stale: the other Mac shows nothing either way.
            guard !(entries.isEmpty && shared.isEmpty) else { return }
            guard Date().timeIntervalSince(lastWriteDate) > Self.heartbeat else { return }
        } else if !force {
            let interval = alertKeys != lastAlerts ? Self.alertInterval : Self.threadInterval
            guard Date().timeIntervalSince(lastWriteDate) > interval else { return }
        }
        var stamped = body
        stamped["updated"] = Date().timeIntervalSince1970
        guard let out = try? JSONSerialization.data(withJSONObject: stamped, options: [.sortedKeys]) else { return }
        let target = file(for: host)
        queue.async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? out.write(to: target, options: .atomic)
        }
        lastWritten = data
        lastAlerts = alertKeys
        lastWriteDate = Date()
    }

    /// Waits for pending writes, so the last state lands before Nook quits.
    func flush() { queue.sync {} }

    private func deliver(_ host: String, _ alerts: [AgentAlert], _ threads: [AgentSession]) {
        DispatchQueue.main.async { [weak self] in self?.onRemote?(host, alerts, threads) }
    }

    private func contents(of url: URL) -> Data? {
        guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        else { return nil }
        if let hit = cached[url], hit.0 == date { return hit.1 }
        guard let data = try? Data(contentsOf: url) else { return nil }
        cached[url] = (date, data)
        return data
    }

    private func read() {
        guard let directory else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var seen = Set<String>()
        for url in files where url.lastPathComponent.hasPrefix("agents-") && url.pathExtension == "json" {
            let name = String(url.deletingPathExtension().lastPathComponent.dropFirst("agents-".count))
            guard name != host else { continue }
            seen.insert(name)
            guard Prefs.bool(Prefs.shareAcrossMacs),
                  let data = contents(of: url),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let updated = json["updated"] as? Double,
                  Date().timeIntervalSince1970 - updated < Self.staleAfter
            else {
                deliver(name, [], [])
                continue
            }
            let alerts = (json["alerts"] as? [[String: Any]] ?? []).compactMap { entry -> AgentAlert? in
                guard let source = entry["source"] as? String else { return nil }
                let created = Date(timeIntervalSince1970: entry["created"] as? Double ?? updated)
                guard Date().timeIntervalSince(created) < Self.alertLifetime else { return nil }
                var alert = AgentAlert(source: source, message: entry["message"] as? String ?? "Needs you",
                                       session: entry["session"] as? String ?? "")
                alert.host = name
                alert.created = created
                return alert
            }
            let threads = (json["threads"] as? [[String: Any]] ?? []).compactMap { entry -> AgentSession? in
                guard let source = entry["source"] as? String, let session = entry["session"] as? String,
                      let state = AgentSession.State(rawValue: entry["state"] as? String ?? "") else { return nil }
                return AgentSession(source: source, session: session, host: name,
                                    folder: entry["folder"] as? String ?? "", prompt: entry["prompt"] as? String ?? "",
                                    title: entry["title"] as? String ?? "",
                                    state: state, updated: Date(timeIntervalSince1970: entry["updated"] as? Double ?? updated))
            }
            deliver(name, alerts, threads)
        }
        // A Mac whose file disappeared takes its alerts with it.
        for gone in knownHosts.subtracting(seen) { deliver(gone, [], []) }
        knownHosts = seen
    }

    private func file(for host: String) -> URL {
        directory!.appendingPathComponent("agents-\(host).json")
    }

    /// "Michael’s Mac Studio" → "Mac Studio", "MichDol's MacBook Air" → "MacBook Air".
    static func shortName(_ name: String) -> String {
        for mark in ["’s ", "'s "] {
            if let range = name.range(of: mark) { return String(name[range.upperBound...]) }
        }
        return name
    }
}
