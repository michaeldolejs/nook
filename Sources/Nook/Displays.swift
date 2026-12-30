import AppKit

/// One connected display, as the settings show it.
struct Display: Identifiable, Equatable {
    /// Stays the same across restarts and reconnecting, unlike the system's display number.
    let id: String
    let name: String
    /// Position among the other displays, in points; y grows upwards.
    let frame: CGRect
    let hasNotch: Bool
    let isBuiltIn: Bool
    /// The display with the menu bar and the Dock in the system's settings.
    let isMain: Bool
}

/// Where Nook appears. A closed lid takes the built-in display off the list,
/// so whatever is chosen, Nook always lands on a display that is there.
enum DisplayChoice: String {
    case main, notch, external
    /// The display whose id is saved in the settings.
    case fixed

    /// The chosen display, or the main one when the choice is not connected.
    static func pick(_ choice: DisplayChoice, id: String, from displays: [Display]) -> Display? {
        let main = displays.first(where: \.isMain) ?? displays.first
        switch choice {
        case .main: return main
        case .notch: return displays.first(where: \.hasNotch) ?? main
        // With more monitors, the main one wins if it is among them.
        case .external: return main.flatMap { $0.isBuiltIn ? nil : $0 } ?? displays.first { !$0.isBuiltIn } ?? main
        case .fixed: return displays.first { $0.id == id } ?? main
        }
    }
}

extension NSScreen {
    private var number: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    var display: Display {
        let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue()
        return Display(id: uuid.flatMap { CFUUIDCreateString(nil, $0) as String? } ?? "\(number)",
                       name: localizedName, frame: frame, hasNotch: safeAreaInsets.top > 0,
                       isBuiltIn: CGDisplayIsBuiltin(number) != 0, isMain: self == NSScreen.screens.first)
    }
}
