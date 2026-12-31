import SwiftUI

/// Notch shape: flares outward at the top, rounded at the bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let tr = topRadius, br = min(bottomRadius, h / 2)
        // Cubic curves with the handles pulled well past a circular arc, so the
        // outline eases into each corner instead of turning abruptly.
        let k: CGFloat = 0.72
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addCurve(to: CGPoint(x: tr, y: tr),
                   control1: CGPoint(x: tr * k, y: 0), control2: CGPoint(x: tr, y: tr * (1 - k)))
        p.addLine(to: CGPoint(x: tr, y: h - br))
        p.addCurve(to: CGPoint(x: tr + br, y: h),
                   control1: CGPoint(x: tr, y: h - br * (1 - k)), control2: CGPoint(x: tr + br * (1 - k), y: h))
        p.addLine(to: CGPoint(x: w - tr - br, y: h))
        p.addCurve(to: CGPoint(x: w - tr, y: h - br),
                   control1: CGPoint(x: w - tr - br * (1 - k), y: h), control2: CGPoint(x: w - tr, y: h - br * (1 - k)))
        p.addLine(to: CGPoint(x: w - tr, y: tr))
        p.addCurve(to: CGPoint(x: w, y: 0),
                   control1: CGPoint(x: w - tr, y: tr * (1 - k)), control2: CGPoint(x: w - tr * k, y: 0))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController
    @ObservedObject var battery: BatteryMonitor
    @AppStorage(Prefs.outline) private var outline = true

    var body: some View {
        let size = model.currentSize
        let shape = NotchShape(topRadius: NotchModel.ear, bottomRadius: model.expanded ? 30 : 14)

        ZStack(alignment: .top) {
            shape.fill(.black)
            if model.expanded, model.panel == .agents {
                ThreadList(model: model)
                    .transition(.asymmetric(
                        insertion: .blurFade.combined(with: .scale(scale: 0.9, anchor: .top))
                            .animation(.spring(response: 0.42, dampingFraction: 0.86).delay(0.07)),
                        removal: .blurFade.animation(.easeOut(duration: 0.12))))
            } else if model.expanded {
                ExpandedContent(model: model, media: media, battery: battery)
                    .transition(.asymmetric(
                        insertion: .blurFade.combined(with: .scale(scale: 0.9, anchor: .top))
                            .animation(.spring(response: 0.42, dampingFraction: 0.86).delay(0.07)),
                        removal: .blurFade.animation(.easeOut(duration: 0.12))))
            }
            if model.expanded, model.hasPhysicalNotch {
                ExpandedCorners(model: model, media: media)
                    .transition(.blurFade.animation(.easeOut(duration: 0.2)))
            }
            if !model.expanded {
                CollapsedContent(model: model, media: media)
                    .transition(.asymmetric(
                        insertion: .blurFade.animation(.easeOut(duration: 0.22).delay(0.16)),
                        removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(outline ? 0.14 : 0), lineWidth: 1))
        .shadow(color: .black.opacity(model.expanded ? 0.35 : 0), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !model.expanded else { return }
            // A waiting alert takes the click straight to the agent.
            if let alert = model.alerts.first { alert.openApp() } else {
                model.panel = model.showsMedia || model.workingCount == 0 ? .player : .agents
                model.expanded = true
            }
        }
        .contextMenu {
            Button("Settings…") { NotificationCenter.default.post(name: .nookOpenSettings, object: nil) }
            Divider()
            Button("Quit Nook") { NSApp.terminate(nil) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Opening has a little bounce; closing settles faster and without overshoot.
        .animation(model.expanded
                   ? .spring(response: 0.44, dampingFraction: 0.74)
                   : .spring(response: 0.34, dampingFraction: 0.9), value: model.expanded)
        .animation(.spring(response: 0.26, dampingFraction: 0.7), value: model.hovering)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: model.collapsedSize)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: model.alerts)
        .preferredColorScheme(.dark)
    }
}

/// Fades content in and out through a soft blur instead of a plain cross-fade.
private struct BlurFade: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content.blur(radius: amount).opacity(amount > 0 ? 0 : 1)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurFade(amount: 8), identity: BlurFade(amount: 0))
    }
}

extension Notification.Name {
    static let nookOpenSettings = Notification.Name("nookOpenSettings")
}

// MARK: Collapsed

private struct CollapsedContent: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController

    /// On a real notch the middle is the camera, so content sits in the side slots.
    private var usesCenter: Bool { !model.hasPhysicalNotch }

    /// The left icon sits near the edge, mirroring the label on the right.
    /// Only the artwork beside a real notch keeps its slot centred.
    private var iconHugsEdge: Bool { usesCenter || model.hud != nil }

    /// Music or an agent's notice beside a real notch: the cover sits as far from the side as from
    /// the bottom, and the right side mirrors it.
    private var mediaSlots: Bool {
        !usesCenter && (model.lineNotice || (model.showsMedia && model.hud == nil))
    }
    private var artworkSize: CGFloat { model.collapsedArtwork }
    private var mediaInset: CGFloat { (model.baseSize.height - artworkSize) / 2 }

    var body: some View {
        VStack(spacing: 0) {
            slots
            if model.showsSources {
                SourceList(model: model, media: media)
                    .transition(.blurFade)
            }
            if let under = model.underLine {
                // Song and artist, as on a display without a notch, or what an
                // agent needs.
                line(under.lead, under.rest)
                    .padding(.horizontal, NotchModel.ear + 8)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: NotchModel.peekHeight, alignment: .top)
                    .transition(.blurFade)
            }
            if model.showsHoverControls {
                HoverControls(media: media)
                    .frame(height: NotchModel.hoverControlsHeight, alignment: .top)
                    .transition(.blurFade)
            }
        }
    }

    private var slots: some View {
        HStack(spacing: 0) {
            // Fixed slots, so an empty one still holds its place and the centre
            // stays centred. Slot content hugs the outer edge.
            Color.clear.frame(width: model.sideWidth)
                .overlay(alignment: mediaSlots ? .leading : iconHugsEdge ? .leading : .center) {
                    left.padding(.leading, mediaSlots ? mediaInset : iconHugsEdge ? 7 : 0)
                }
            center.frame(width: model.centerWidth)
            Color.clear.frame(width: model.sideWidth)
                .overlay(alignment: mediaSlots ? .trailing : usesCenter ? .trailing : .center) {
                    right.padding(.trailing, mediaSlots ? 6 : usesCenter ? 7 : 0)
                }
        }
        .padding(.horizontal, NotchModel.ear)
        .frame(height: model.baseSize.height)
    }

    private func symbol(_ name: String, color: Color = .white, value: Double? = nil) -> some View {
        Image(systemName: name, variableValue: value)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(color)
    }

    private func label(_ text: String, color: Color = .white) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
    }

    /// Two-tone line for the centre: a strong lead and a quieter rest.
    private func line(_ lead: String, _ rest: String = "") -> some View {
        (Text(lead).foregroundColor(.white) + Text(rest.isEmpty ? "" : "  " + rest).foregroundColor(.white.opacity(0.55)))
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 4)
    }

    /// The right side of a line notice: its icon, or the other Mac's, and
    /// how many are waiting when there are more. The name is in the line.
    private func noticeIcon(_ name: String, color: NSColor, count: Int = 1) -> some View {
        HStack(spacing: 2) {
            symbol(name, color: Color(nsColor: color))
            if count > 1 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: color))
            }
        }
        .fixedSize()
    }

    private var cover: some View {
        let size = artworkSize
        return Artwork(image: media.artwork, size: size, radius: 5)
            .overlay {
                // With the agents on the right, the waveform moves onto
                // the cover; a click on it plays or pauses.
                if model.agentAppRunning {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(.black.opacity(media.isPlaying ? 0.35 : 0.5))
                        if media.isPlaying {
                            PlayingBars(active: true).frame(width: size * 0.5, height: size * 0.45)
                        } else {
                            Image(systemName: "pause.fill")
                                .font(.system(size: size * 0.38, weight: .bold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { media.playPause() }
                }
            }
    }

    @ViewBuilder private var left: some View {
        switch model.hud {
        case .volume(let value, let muted):
            symbol(muted || value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: Double(value))
        case .battery(_, let event):
            switch event {
            case .connected: symbol("bolt.fill", color: .green)
            case .disconnected: symbol("bolt.slash.fill")
            case .low: symbol("battery.25percent", color: .red)
            case .charged: symbol("battery.100percent", color: .green)
            }
        case .device:
            symbol("headphones")
        case .done, .focus, nil:
            if model.showsCover {
                cover
            } else if !model.lineNotice, model.workingCount > 0 {
                AgentIcon(kind: model.busyAgents.first?.kind ?? .claude, working: true)
            }
        }
    }

    @ViewBuilder private var center: some View {
        if usesCenter {
            switch model.hud {
            case .volume(let value, let muted):
                LevelBar(value: muted ? 0 : CGFloat(value))
                    .frame(height: 5)
                    .padding(.horizontal, 6)
            case .battery(let level, let event):
                line(event.title, percentText(level))
            case .device(let name):
                line(name)
            case .focus(let focus):
                line(focus.name, focus.isOn ? "On" : "Off")
            case .done(let name):
                line(name, "Done")
            case nil:
                if let alert = model.alerts.first {
                    line(alert.title, alert.message)
                } else if model.showsMedia {
                    line(media.title, media.artist)
                } else if model.workingCount > 0 {
                    line(model.workingName, "Working")
                }
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var right: some View {
        switch model.hud {
        case .volume(let value, let muted):
            if !usesCenter {
                LevelBar(value: muted ? 0 : CGFloat(value)).frame(width: 36, height: 5)
            }
        case .battery(let level, _):
            if !usesCenter { label(percentText(level)) }
        case .device(let name):
            if !usesCenter { label(name) }
        case .focus(let focus):
            // A custom Focus may use a symbol only the system has.
            let known = NSImage(systemSymbolName: focus.symbol, accessibilityDescription: nil) != nil
            noticeIcon(known ? focus.symbol : "moon.fill", color: focus.isOn ? .systemIndigo : .gray)
        case .done(let name):
            // A checkmark in the agent's own colour.
            noticeIcon("checkmark.circle.fill", color: (AgentKind(rawValue: name.lowercased()) ?? .claude).color)
        case nil:
            if let alert = model.alerts.first {
                let kind = AgentKind(rawValue: alert.source) ?? .claude
                noticeIcon(alert.host.isEmpty ? kind.symbol : "desktopcomputer", color: kind.color, count: model.alerts.count)
            } else if model.showsMedia {
                // Beside the music, the right side tells how the agents are doing.
                // With an agent app open the right side shows the agents;
                // otherwise the waveform.
                if model.agentAppRunning {
                    AgentStatus(model: model)
                } else {
                    PlayPauseBars(media: media)
                        .frame(width: 16, height: 12)
                }
            } else if model.workingCount > 0 {
                Text("\(model.workingCount)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    // One agent: its colour, like its icon on the left.
                    .foregroundStyle(model.busyAgents.count == 1 ? Color(nsColor: model.busyAgents[0].kind.color) : .white.opacity(0.7))
                    .fixedSize()
                    .padding(.horizontal, usesCenter ? 6 : 3)
            }
        }
    }
}

// MARK: Expanded

private struct ExpandedContent: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        VStack(spacing: 8) {
            if let alert = model.alerts.first {
                AlertRow(alert: alert, extra: model.alerts.count - 1) {
                    // The alert clears itself once the agent carries on.
                    alert.openApp()
                } dismiss: {
                    model.dismiss(alert)
                }
                .frame(height: NotchModel.alertRowHeight - 8)
                .padding(.horizontal, -4)
            }
            player
        }
        // Under a real notch the content tucks right up against the camera area.
        .padding(.top, model.topInset + (model.hasPhysicalNotch ? 0 : 4))
        .padding(.horizontal, model.hasPhysicalNotch ? 20 : 18)
        .padding(.bottom, 6)
        .frame(width: model.expandedSize.width, height: model.expandedSize.height, alignment: .top)
    }

    private var player: some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                Artwork(image: media.artwork, size: 40, radius: 9)
                    .onTapGesture { media.openSourceApp() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasTrack ? media.title : "Nothing playing")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(media.hasTrack ? media.artist : "Spotify or Music")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                // The song's name opens the player app, just like the cover.
                .contentShape(Rectangle())
                .onTapGesture { media.openSourceApp() }
                Spacer(minLength: 8)
                PlayPauseBars(media: media)
                    .frame(width: 16, height: 14)
                    .opacity(media.hasTrack ? 1 : 0)
            }

            ProgressRow(media: media, model: model)

            HStack(spacing: 4) {
                ControlButton(model: model, symbol: "backward.fill", size: 14) { media.previous() }
                ControlButton(model: model, symbol: media.isPlaying ? "pause.fill" : "play.fill", size: 19) { media.playPause() }
                ControlButton(model: model, symbol: "forward.fill", size: 14) { media.next() }
            }
            .disabled(!media.hasTrack)
            .opacity(media.hasTrack ? 1 : 0.35)
        }
    }
}

/// Track progress with times and a knob that can be dragged to seek.
private struct ProgressRow: View {
    @ObservedObject var media: MediaController
    /// Holds the drag fraction and hover state; the track follows the drag live.
    @ObservedObject var model: NotchModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let played = media.duration > 0 ? media.position(at: context.date) / media.duration : 0
            let fraction = model.seekFraction ?? played
            let position = fraction * media.duration
            let active = model.progressHovered || model.seekFraction != nil
            HStack(spacing: 10) {
                time(position)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        LevelBar(value: CGFloat(fraction))
                            .frame(height: active ? 6 : 4)
                        Circle()
                            .fill(.white)
                            .frame(width: 11, height: 11)
                            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                            .offset(x: CGFloat(fraction) * geo.size.width - 5.5)
                            .scaleEffect(active ? 1 : 0.01)
                            .opacity(active ? 1 : 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            model.seekFraction = min(max(0, Double(drag.location.x / geo.size.width)), 1)
                        }
                        .onEnded { _ in
                            if let target = model.seekFraction { media.seek(to: target * media.duration) }
                            model.seekFraction = nil
                        })
                    .onHover { model.progressHovered = $0 }
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: active)
                }
                time(media.duration > 0 ? position - media.duration : 0)
            }
            .frame(height: 12)
        }
    }

    /// Each label sits in a column as wide as the artwork, centred, so the
    /// elapsed time is centred under the cover and the bar starts under the title.
    private func time(_ seconds: Double) -> some View {
        let total = Int(abs(seconds).rounded(.down))
        let text = String(format: "%@%d:%02d", seconds < 0 ? "-" : "", total / 60, total % 60)
        return Text(text)
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
            .frame(width: 40)
    }
}

// MARK: Components

private struct AlertRow: View {
    let alert: AgentAlert
    let extra: Int
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            let kind = AgentKind(rawValue: alert.source) ?? .claude
            Image(systemName: kind.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(nsColor: kind.color))
            Text(alert.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            Text(alert.message)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            Spacer(minLength: 4)
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.orange)
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.1)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

/// How many alerts are waiting for the user.
private struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.1)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct ControlButton: View {
    @ObservedObject var model: NotchModel
    let symbol: String
    let size: CGFloat
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        let hovering = model.hoveredControl == symbol
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 28)
                .background(Circle().fill(.white.opacity(hovering ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { model.hoveredControl = symbol } else if hovering { model.hoveredControl = nil }
        }
    }
}

private struct LevelBar: View {
    let value: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
    }
}

/// The playing waveform. The bars move by Core Animation, which the system
/// runs on its own: Nook does no work per frame (a SwiftUI timeline here kept
/// the whole notch redrawing and cost several percent of CPU).
private struct PlayingBars: NSViewRepresentable {
    let active: Bool
    @AppStorage(Prefs.animateWaveform) private var animated = true

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) {
        view.active = active
        view.animated = animated
    }
}

final class BarsView: NSView {
    private let bars: [CALayer] = (0..<4).map { _ in CALayer() }
    var active = false { didSet { if active != oldValue { refresh() } } }
    var animated = true { didSet { if animated != oldValue { refresh() } } }
    /// Heights of the bars while playing without animation.
    private static let still: [CGFloat] = [0.5, 1, 0.7, 0.4]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for bar in bars { layer?.addSublayer(bar) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let width: CGFloat = 1.5, gap: CGFloat = 2.5
        let total = CGFloat(bars.count) * width + CGFloat(bars.count - 1) * gap
        var x = (bounds.width - total) / 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for bar in bars {
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
            bar.position = CGPoint(x: x + width / 2, y: bounds.midY)
            bar.cornerRadius = width / 2
            x += width + gap
        }
        CATransaction.commit()
        refresh()
    }

    private func refresh() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (index, bar) in bars.enumerated() {
            bar.backgroundColor = NSColor.white.withAlphaComponent(active ? 0.6 : 0.3).cgColor
            bar.removeAllAnimations()
            bar.transform = CATransform3DMakeScale(1, active ? (animated ? 1 : Self.still[index]) : 0.3, 1)
            guard active, animated else { continue }
            let i = Double(index)
            let pulse = CABasicAnimation(keyPath: "transform.scale.y")
            pulse.fromValue = 0.35
            pulse.toValue = 1.0
            pulse.duration = 0.32 + i * 0.07
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timeOffset = i * 0.13
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(pulse, forKey: "pulse")
        }
        CATransaction.commit()
    }
}

/// The waveform doubles as a play/pause switch: a click stops the music,
/// another starts it again. Paused, the bars lie flat.
private struct PlayPauseBars: View {
    @ObservedObject var media: MediaController

    var body: some View {
        PlayingBars(active: media.isPlaying)
            .padding(6)
            .contentShape(Rectangle())
            .onTapGesture { media.playPause() }
            .padding(-6)
            .help(media.isPlaying ? "Pause" : "Play")
    }
}

/// An agent is at work: a slowly breathing orange sparkle.
/// An orange sparkle that slowly breathes while an agent works. Core Animation
/// runs the pulse on its own, so it costs Nook nothing per frame.
private struct WorkingSparkle: NSViewRepresentable {
    var symbol = "sparkle"
    var color: NSColor = .systemOrange
    var size: CGFloat = 14
    @AppStorage(Prefs.animateAgents) private var animated = true
    func makeNSView(context: Context) -> SparkleView { SparkleView(symbol: symbol, color: color) }
    func updateNSView(_ view: SparkleView, context: Context) {
        view.animated = animated
        view.color = color
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SparkleView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class SparkleView: NSView {
    private let icon = CALayer()
    var animated = true { didSet { if animated != oldValue { breathe() } } }

    private let symbol: String
    var color: NSColor { didSet { if color != oldValue { draw() } } }

    init(symbol: String, color: NSColor) {
        self.symbol = symbol
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        icon.contentsGravity = .resizeAspect
        layer?.addSublayer(icon)
        draw()
    }

    private func draw() {
        let config = NSImage.SymbolConfiguration(pointSize: symbol == "sparkle" ? 12 : 10, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        icon.contents = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        icon.frame = bounds
        icon.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        breathe()
    }

    private func breathe() {
        guard animated else { return icon.removeAnimation(forKey: "breathe") }
        guard icon.animation(forKey: "breathe") == nil else { return }
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 1.0
        breathe.toValue = 0.35
        breathe.duration = 1.1
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        icon.add(breathe, forKey: "breathe")
    }
}

/// Agent status beside the music: a breathing orange sparkle while an
/// agent works (faint when all is quiet) and how many threads there are.
private struct AgentStatus: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let busy = model.busyAgents
        // The slot beside a real notch is under 30 pt wide: everything here is
        // sized to fit it, and never squeezed, which would cut the number off.
        HStack(spacing: busy.count == 3 ? 3 : 2) {
            // One at work: its icon and how many threads. Two: both icons, no
            // room for counts. More: a dot in each colour. None: a faint sparkle.
            switch busy.count {
            case 0:
                AgentIcon(kind: .claude, working: false, size: 12)
            case 1:
                AgentIcon(kind: busy[0].kind, working: true, size: 12)
                Text("\(busy[0].count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: busy[0].kind.color))
            case 2:
                ForEach(busy, id: \.kind) { AgentIcon(kind: $0.kind, working: true, size: 11) }
            default:
                ForEach(busy, id: \.kind) { WorkingSparkle(symbol: "circle.fill", color: $0.kind.color, size: busy.count == 3 ? 6 : 4.5) }
            }
        }
        .fixedSize()
        .animation(.easeOut(duration: 0.2), value: busy.map { "\($0.kind)\($0.count)" })
    }
}

/// The agent's mark in its colour, breathing while at work.
private struct AgentIcon: View {
    let kind: AgentKind
    let working: Bool
    var size: CGFloat
    /// Held here so that a new colour in the settings redraws the icon.
    private let color: NSColor

    init(kind: AgentKind, working: Bool, size: CGFloat = 14) {
        self.kind = kind
        self.working = working
        self.size = size
        color = kind.color
    }

    var body: some View {
        if working {
            // A view of its own per agent: the drawn symbol is fixed once made.
            WorkingSparkle(symbol: kind.symbol, color: color, size: size).id(kind)
        } else {
            Image(systemName: kind.symbol)
                .font(.system(size: kind == .claude ? 12 : 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.3))
        }
    }
}

// MARK: Hover controls

/// Under the song while hovering: back, play/pause, forward, and a thin bar.
private struct HoverControls: View {
    @ObservedObject var media: MediaController

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 26) {
                button("backward.fill", size: 11) { media.previous() }
                button(media.isPlaying ? "pause.fill" : "play.fill", size: 14) { media.playPause() }
                button("forward.fill", size: 11) { media.next() }
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let total = max(media.duration, 0)
                let done = total > 0 ? media.position(at: context.date) / total : 0
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white.opacity(0.75)).frame(width: geo.size.width * done)
                    }
                }
                .frame(height: 3)
            }
            .padding(.horizontal, NotchModel.ear + 24)
        }
    }

    private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 26, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Sources

/// Two or more players at once: each on a line, with a button to pause it.
private struct SourceList: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController

    var body: some View {
        VStack(spacing: 0) {
            ForEach(model.playingSources) { player in
                HStack(spacing: 8) {
                    (Text(player.app).foregroundColor(.white)
                     + Text(player.title.isEmpty ? "" : "  " + player.title).foregroundColor(.white.opacity(0.55)))
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button { media.pause(player) } label: {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 22, height: 18)
                            .background(Capsule().fill(.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help("Pause \(player.app)")
                }
                .frame(height: NotchModel.sourceRowHeight)
            }
        }
        .padding(.horizontal, NotchModel.ear + 10)
        .padding(.bottom, 6)
    }
}

// MARK: Corners

/// Beside the camera in the open panel: the cover on the left, the agents on
/// the right, just as in the closed notch. In the thread list they line up
/// with the row icons and the times.
private struct ExpandedCorners: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var media: MediaController

    var body: some View {
        let artwork = model.collapsedArtwork
        let list = model.panel == .agents
        // Thread list: rows sit 14 + 8 pt in, their 16 pt icon column is centred on it.
        let leading = list ? 14 + 8 + (16 - artwork) / 2 : 20
        let trailing: CGFloat = list ? 14 + 8 : 20
        HStack(spacing: 0) {
            // The player shows the big cover right below, so only the list gets it.
            if model.showsMedia, list {
                Artwork(image: media.artwork, size: artwork, radius: 5)
            }
            Spacer(minLength: 0)
            AgentStatus(model: model)
        }
        .padding(.leading, leading)
        .padding(.trailing, trailing)
        .frame(width: model.expandedSize.width, height: model.baseSize.height)
        .allowsHitTesting(false)
    }
}

// MARK: Threads

/// Expanded list of the agents' threads: what each one is doing.
private struct ThreadList: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let threads = model.threads
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                if threads.isEmpty {
                    Text("No threads yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(height: NotchModel.threadRowHeight)
                }
                // One list: all agents together, newest first.
                ForEach(threads) { thread in
                    ThreadRow(model: model, thread: thread)
                }
            }
        }
        .frame(height: model.threadListHeight)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.top, model.topInset + 8)
        .padding(.horizontal, model.hasPhysicalNotch ? 14 : 12)
        .padding(.bottom, 10)
        .frame(width: model.expandedSize.width, height: model.expandedSize.height, alignment: .top)
    }
}

private struct ThreadRow: View {
    @ObservedObject var model: NotchModel
    let thread: AgentSession

    private var title: String {
        // The thread's own title reads best; the project folder stands in for it.
        [thread.displayName, thread.title.isEmpty ? thread.folder : thread.title, thread.host]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var detail: String {
        switch thread.state {
        case .waiting:
            return model.alerts.first { $0.session == thread.session && $0.host == thread.host }?.message ?? "Needs you"
        case .working: return thread.prompt.isEmpty ? "Working…" : thread.prompt
        // An idle thread: what it was last asked, or at least where it works.
        case .done: return thread.prompt.isEmpty ? (thread.folder.isEmpty ? "Idle" : thread.folder) : thread.prompt
        }
    }

    private var age: String {
        let seconds = Int(Date().timeIntervalSince(thread.updated))
        if seconds < 60 { return "now" }
        // Numbers in the system format; Foundation's Czech short minute is "m", not "min".
        if seconds < 3600 { let n = (seconds / 60).formatted(); return "\(n)m" }
        let n = (seconds / 3600).formatted()
        return "\(n)h"
    }

    @ViewBuilder private var icon: some View {
        switch thread.state {
        case .working: AgentIcon(kind: AgentKind(rawValue: thread.source) ?? .claude, working: true)
        case .waiting:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(nsColor: (AgentKind(rawValue: thread.source) ?? .claude).color).opacity(0.85))
        }
    }

    var body: some View {
        let hovered = model.hoveredControl == thread.id
        HStack(spacing: 9) {
            icon.frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(thread.state == .done ? 0.45 : 0.65))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Text(age)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(.horizontal, 8)
        .frame(height: NotchModel.threadRowHeight)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(hovered ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { model.hoveredControl = thread.id } else if model.hoveredControl == thread.id { model.hoveredControl = nil }
        }
        .onTapGesture { thread.open() }
    }
}
