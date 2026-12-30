import Foundation

/// A Focus being switched on or off.
struct FocusChange: Equatable {
    let name: String
    let symbol: String
    let isOn: Bool
}

/// Notices when a Focus (Do Not Disturb, Work…) turns on or off.
///
/// macOS tells this only to its own apps, and its records need Full Disk
/// Access. It does write one line to the system log for every change, though,
/// so Nook follows that one kind of line with the `log` tool. It sleeps in
/// between and costs next to nothing; it only runs while the setting is on.
final class FocusMonitor {
    var onChange: ((FocusChange) -> Void)?
    private var process: Process?
    private var buffer = Data()

    var isRunning: Bool { process?.isRunning == true }

    func setRunning(_ run: Bool) {
        if run, !isRunning { start() } else if !run { stop() }
    }

    private func start() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The shell waits on its input, which closes when Nook ends in any way,
        // and then takes `log` down with it.
        task.arguments = ["-c", """
            /usr/bin/log stream --style compact --predicate \
            'subsystem == "com.apple.donotdisturb" AND category == "BiomeDonation"' &
            cat > /dev/null; kill $!
            """]
        let output = Pipe()
        task.standardInput = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.received(data) }
        }
        guard (try? task.run()) != nil else { return }
        buffer = Data()
        process = task
    }

    private func stop() {
        try? (process?.standardInput as? Pipe)?.fileHandleForWriting.close()
        process = nil
    }

    private func received(_ data: Data) {
        guard process != nil else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[..<end], as: UTF8.self)
            buffer = Data(buffer[buffer.index(after: end)...])
            if let change = Self.parse(line) { onChange?(change) }
        }
    }

    /// "… donated for mode begin: … to=<DNDMode: 0x…; name: Work; modeIdentifier: …; symbolImageName: moon.fill; …"
    static func parse(_ line: String) -> FocusChange? {
        let on = line.contains("for mode begin:")
        guard on || line.contains("for mode end:"),
              let name = field("name", before: "modeIdentifier", in: line), !name.isEmpty else { return nil }
        return FocusChange(name: name, symbol: field("symbolImageName", before: "tintColorName", in: line) ?? "", isOn: on)
    }

    private static func field(_ key: String, before next: String, in line: String) -> String? {
        guard let start = line.range(of: "; \(key): "),
              let end = line.range(of: "; \(next):", range: start.upperBound..<line.endIndex) else { return nil }
        return String(line[start.upperBound..<end.lowerBound])
    }
}
