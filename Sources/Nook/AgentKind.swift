import AppKit

/// The agents Nook knows, and everything that differs between them. The raw
/// value is the source name hooks report under.
enum AgentKind: String, CaseIterable {
    case claude, codex, antigravity

    var name: String { rawValue.capitalized }

    /// The apps that count as this agent being open.
    var appIDs: [String] {
        switch self {
        case .claude: return ["com.anthropic.claudefordesktop"]
        case .codex: return ["com.openai.codex"]
        case .antigravity: return ["com.google.antigravity", "com.google.antigravity-ide"]
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "sparkle"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "arrowtriangle.up.fill"
        }
    }

    var color: NSColor {
        switch self {
        case .claude: return .systemOrange
        case .codex: return .systemBlue
        case .antigravity: return .systemGreen
        }
    }

    /// Settings key of the switch that follows this agent.
    var followKey: String {
        switch self {
        case .claude: return Prefs.followClaude
        case .codex: return Prefs.followCodex
        case .antigravity: return Prefs.followAntigravity
        }
    }
}
