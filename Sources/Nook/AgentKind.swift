import AppKit

/// The agents Nook knows, and everything that differs between them. The raw
/// value is the source name hooks report under.
enum AgentKind: String, CaseIterable {
    case claude, codex, antigravity, opencode

    var name: String { self == .opencode ? "OpenCode" : rawValue.capitalized }

    /// The apps that count as this agent being open.
    var appIDs: [String] {
        switch self {
        case .claude: return ["com.anthropic.claudefordesktop"]
        case .codex: return ["com.openai.codex"]
        case .antigravity: return ["com.google.antigravity", "com.google.antigravity-ide"]
        case .opencode: return ["ai.opencode.desktop"]
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "arrowtriangle.up.fill"
        case .opencode: return "square.inset.filled"
        }
    }

    /// The user's colour from the settings, or the agent's own.
    var color: NSColor { NSColor(hex: Prefs.string(colorKey)) ?? defaultColor }

    /// Settings key of the chosen colour, kept as "#RRGGBB"; empty means the default.
    var colorKey: String { "agentColor." + rawValue }

    var defaultColor: NSColor {
        switch self {
        case .claude: return .systemOrange
        case .codex: return .systemBlue
        case .antigravity: return .systemGreen
        case .opencode: return .systemPurple
        }
    }

    /// Settings key of the switch that follows this agent.
    var followKey: String {
        switch self {
        case .claude: return Prefs.followClaude
        case .codex: return Prefs.followCodex
        case .antigravity: return Prefs.followAntigravity
        case .opencode: return Prefs.followOpenCode
        }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var hex: String {
        guard let color = usingColorSpace(.sRGB) else { return "" }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent]
        return "#" + parts.map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
}
