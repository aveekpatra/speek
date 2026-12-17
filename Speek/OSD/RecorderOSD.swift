import SwiftUI
import AppKit

/// How the indicator looks while you speak: a small pill, or the full panel from the
/// first Speek (waveform plus Stop and Cancel). Once you stop speaking both show the
/// pill, so nothing large sits over the prompt box of the app you dictated into.
enum IndicatorStyle: String, CaseIterable, Identifiable {
    case pill
    case full

    static let key = "speek.osd.style"
    var id: String { rawValue }
    var title: String { self == .full ? "Full" : "Pill" }
    static var selected: IndicatorStyle {
        UserDefaults.standard.string(forKey: key).flatMap(IndicatorStyle.init(rawValue:)) ?? .pill
    }
}

/// Where the indicator sits: centered on one edge of the screen you are working on.
enum IndicatorPosition: String, CaseIterable, Identifiable {
    case bottom
    case top
    case left
    case right

    static let key = "speek.osd.position"
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    static var selected: IndicatorPosition {
        UserDefaults.standard.string(forKey: key).flatMap(IndicatorPosition.init(rawValue:)) ?? .bottom
    }

    var alignment: Alignment {
        switch self {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }

    var anchor: UnitPoint {
        switch self {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }

    var edge: Edge.Set {
        switch self {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }
}

/// The on-screen indicator, centered on the chosen edge of the screen you are working
/// on. It never takes focus, so the cursor stays in your text field.
@MainActor
final class RecorderOSD {
    static let shared = RecorderOSD()
    private var panel: OSDPanel?
    private var hideWork: DispatchWorkItem?

    /// Shows, updates, or hides the pill to match the dictation state.
    func update() {
        let controller = DictationController.shared
        let learned = CorrectionLearner.shared.notice != nil && controller.phase == .idle
        let visible = controller.phase != .idle || learned
        if visible {
            hideWork?.cancel()
            let panel = self.panel ?? makePanel()
            if !panel.isVisible {
                panel.setFrame(Self.frame(), display: false)
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            }
        } else if let panel, panel.isVisible {
            // Let the pill animate out before the window goes.
            hideWork?.cancel()
            let work = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    private func makePanel() -> OSDPanel {
        let panel = OSDPanel(contentRect: Self.frame())
        let host = NSHostingView(rootView: OSDView(controller: .shared, learner: .shared))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        return panel
    }

    /// How far the window reaches past the screen edge, so shadows are not cut off.
    static let bleed: CGFloat = 24
    /// The gap between the indicator and the edge (the Dock, the menu bar, the side).
    static let gap: CGFloat = 14

    /// On the chosen edge of the screen with the pointer (where you are working),
    /// inside the visible frame. The window is larger than what it shows; its clear
    /// parts let clicks through.
    static func frame() -> NSRect {
        let side = IndicatorPosition.selected == .left || IndicatorPosition.selected == .right
        let size = IndicatorStyle.selected == .full ? NSSize(width: 520, height: 190)
            : NSSize(width: 520, height: side ? 200 : 120)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return NSRect(origin: .zero, size: size) }
        let origin: NSPoint
        switch IndicatorPosition.selected {
        case .bottom: origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY - bleed)
        case .top: origin = NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height + bleed)
        case .left: origin = NSPoint(x: visible.minX - bleed, y: visible.midY - size.height / 2)
        case .right: origin = NSPoint(x: visible.maxX - size.width + bleed, y: visible.midY - size.height / 2)
        }
        return NSRect(origin: origin, size: size)
    }
}

final class OSDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = false
        isMovable = false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

struct OSDView: View {
    @ObservedObject var controller: DictationController
    @ObservedObject var learner: CorrectionLearner
    @ObservedObject private var engine = ParakeetEngine.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(IndicatorStyle.key) private var style = IndicatorStyle.pill
    @AppStorage(IndicatorPosition.key) private var position = IndicatorPosition.bottom

    private var learned: VocabularyEntry? { controller.phase == .idle ? learner.notice : nil }
    private var visible: Bool { controller.phase != .idle || learned != nil }
    /// The full panel only while you speak; transcribing, refining, messages and
    /// "Learned" always use the pill.
    private var showsPanel: Bool { style == .full && controller.phase == .listening }

    var body: some View {
        ZStack {
            if visible {
                if showsPanel {
                    // Appears at once: it follows a key press, many times a day.
                    FullIndicator(controller: controller)
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                } else {
                    pill
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4, anchor: position.anchor).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: position.alignment)
        .padding(position.edge, RecorderOSD.bleed + RecorderOSD.gap)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.58), value: visible)
        .animation(.easeOut(duration: 0.15), value: showsPanel)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.66), value: controller.phase)
        .colorScheme(.dark)
    }

    /// On the left and right edges the pill stands upright while you speak and while
    /// it works. Messages stay horizontal so their text reads.
    private var verticalPill: Bool {
        guard position == .left || position == .right else { return false }
        switch controller.phase {
        case .listening, .transcribing, .refining: return true
        default: return false
        }
    }

    private var pill: some View {
        let vertical = verticalPill
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            content(vertical: vertical)
        }
        .padding(vertical ? .top : .leading, 12)
        .padding(vertical ? .bottom : .trailing, hasTrailingButton ? 4 : 12)
        .frame(minWidth: vertical ? 36 : 96, maxWidth: vertical ? 36 : nil,
               minHeight: vertical ? 72 : 36, maxHeight: vertical ? nil : 36)
        .glassEffect(.clear.tint(Color.black.opacity(0.08)).interactive(), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
        .shadow(color: Color.black.opacity(0.18), radius: 16, x: 0, y: 6)
        .modifier(VoiceBounce(recorder: controller.recorder, active: controller.phase == .listening && !reduceMotion))
        .contentShape(Capsule())
        .onTapGesture {
            switch controller.phase {
            case .listening: controller.toggleFromMenu()
            case .message: controller.dismissMessage()
            default: break
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var hasTrailingButton: Bool {
        if case .message(_, _, true) = controller.phase { return true }
        return learned != nil
    }

    private func content(vertical: Bool) -> some View {
        Group { phaseContent(vertical: vertical) }
            .transition(reduceMotion ? .opacity : AnyTransition(.blurReplace).combined(with: .scale(scale: 0.6)))
    }

    @ViewBuilder private func phaseContent(vertical: Bool) -> some View {
        switch controller.phase {
        case .listening:
            LiveBarsView(recorder: controller.recorder, length: 18, span: 64, vertical: vertical)
            if controller.handsFree {
                Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    .help("Click or press the shortcut to finish")
            }
        case .transcribing, .refining:
            ProgressView().controlSize(.mini).tint(.white)
            if !vertical {
                Text(controller.phase == .refining ? "Refining" : "Transcribing")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.88))
            }
        case .message(let text, let symbol, let copy):
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
            Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
            if copy { PillButton(title: "Copy", symbol: "doc.on.clipboard") { controller.copyPendingText() } }
        case .idle:
            if let learned {
                Image(systemName: "character.book.closed").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.88))
                Text("Learned \u{201C}\(learned.term)\u{201D}").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                PillButton(title: "Undo", symbol: "arrow.uturn.backward") { learner.undoLast() }
            }
        }
    }

    private var accessibilityText: String {
        switch controller.phase {
        case .listening: return "Listening"
        case .transcribing: return "Transcribing"
        case .refining: return "Refining"
        case .message(let text, _, _): return text
        case .idle: return learned.map { "Learned \($0.term)" } ?? ""
        }
    }
}

/// A small dark capsule nested inside the pill, concentric with its edge.
private struct PillButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 29)
            .background(Color.black.opacity(0.78), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// How loud you are speaking, 0...1, above the room's noise floor. Views read it inside
/// their TimelineView on every frame, from the recorder itself: a value passed down
/// from a parent would stay at whatever it was when the parent drew.
@MainActor
private func micLevel(_ recorder: Recorder) -> Double {
    recorder.audioMeter.level
}

/// The pill's waveform, a small version of the full one: a bar comes in on the right
/// 10 times a second, springs up from the midline with a little overshoot, and drifts
/// left as you talk. Silence is a row of dots. On an upright pill the bars come in at
/// the bottom and rise.
struct LiveBarsView: View {
    let recorder: Recorder
    /// The longest a bar gets, across the pill.
    var length: CGFloat = 18
    /// How much of the pill the waveform fills, along it.
    var span: CGFloat = 64
    var vertical = false

    private struct Bar {
        let born: TimeInterval
        let level: Double
    }

    @State private var bars: [Bar] = []
    @State private var lastBar: TimeInterval = 0
    /// dB above the room of your loudest recent syllable: the top of the bars.
    @State private var peak: Double = LiveBarsView.minimumPeak

    private static let interval: TimeInterval = 1.0 / 10.0
    private static let thickness: CGFloat = 3
    private static let gap: CGFloat = 2.5
    private static var speed: CGFloat { (thickness + gap) / CGFloat(interval) }

    var body: some View {
        TimelineView(.animation) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in draw(&gc, size: size, now: now) }
                .onChange(of: context.date) { _, date in add(date.timeIntervalSinceReferenceDate) }
        }
        .frame(width: vertical ? length : span, height: vertical ? span : length)
        .accessibilityHidden(true)
    }

    private func add(_ now: TimeInterval) {
        guard now - lastBar >= Self.interval else { return }
        // Even spacing: each bar is born one interval after the last, unless the
        // timeline paused.
        let born = now - lastBar < Self.interval * 2 ? lastBar + Self.interval : now
        lastBar = born
        bars.append(Bar(born: born, level: Self.scaled(above: recorder.audioMeter.aboveFloor, peak: &peak)))
        let lifetime = TimeInterval((span + Self.thickness) / Self.speed)
        bars.removeAll { now - $0.born > lifetime }
    }

    static let minimumPeak: Double = 18

    /// One bar's height, 0...1, from how far you are above the room (dB). The scale
    /// follows you: your loudest recent syllable reaches the top, and the top falls
    /// 8 dB a second once you are quieter, so soft and loud voices, near or far from
    /// the mic, both show the rise and fall of words. The room and breath (under 5 dB)
    /// stay flat, and a quiet room never stretches to fill the bars.
    static func scaled(above: Double, peak: inout Double) -> Double {
        peak = max(above, peak - 8 * interval, minimumPeak)
        let share = min(1, max(0, (above - 5) / (peak - 5)))
        return pow(share, 1.6)
    }

    /// A spring's step response: 0 at birth, about 25% over at 0.12 s, settled by 0.35 s.
    private static func bounce(_ age: Double) -> Double {
        guard age > 0 else { return 0 }
        return 1 - exp(-age / 0.09) * cos(age * 2 * .pi * 4.2)
    }

    private func draw(_ gc: inout GraphicsContext, size: CGSize, now: TimeInterval) {
        gc.addFilter(.shadow(color: .black.opacity(0.28), radius: 1.2))
        let along = vertical ? size.height : size.width
        let mid = (vertical ? size.width : size.height) / 2
        for bar in bars {
            let age = now - bar.born
            // Distance from the start edge (left, or top on an upright pill).
            let position = along - Self.thickness - CGFloat(age) * Self.speed
            guard position > -Self.thickness else { continue }
            let extent = max(3, CGFloat(bar.level * Self.bounce(age)) * length)
            let fade = min(1, max(0, (position + Self.thickness) / 14))
            let rect = vertical
                ? CGRect(x: mid - extent / 2, y: position, width: extent, height: Self.thickness)
                : CGRect(x: position, y: mid - extent / 2, width: Self.thickness, height: extent)
            gc.fill(Path(roundedRect: rect, cornerRadius: Self.thickness / 2), with: .color(.white.opacity(0.95 * fade)))
        }
    }
}

/// The pill swells a little with your voice, on a loose spring, so it feels alive.
private struct VoiceBounce: ViewModifier {
    @ObservedObject var recorder: Recorder
    let active: Bool

    func body(content: Content) -> some View {
        let level = active ? recorder.audioMeter.level : 0
        content
            .scaleEffect(1 + 0.08 * level)
            .animation(.spring(response: 0.22, dampingFraction: 0.45), value: level)
    }
}

/// Scrolling level history, newest on the right, mirrored around the midline (the full
/// indicator). Before you speak, a dotted baseline fills the empty part.
struct RollingWaveformView: View {
    let recorder: Recorder

    @State private var history: [Double] = []
    @State private var lastSample: TimeInterval = 0

    private let barWidth: CGFloat = 2.5
    private let gap: CGFloat = 2.0
    private let sampleInterval: TimeInterval = 1.0 / 30.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            Canvas { gc, size in draw(&gc, size: size) }
                .onChange(of: context.date) { _, date in append(now: date.timeIntervalSince1970) }
        }
        .accessibilityHidden(true)
    }

    private func append(now: TimeInterval) {
        guard now - lastSample >= sampleInterval else { return }
        lastSample = now
        history.append(micLevel(recorder))

        if history.count > 400 { history.removeFirst(history.count - 400) }
    }

    private func draw(_ gc: inout GraphicsContext, size: CGSize) {
        let period = barWidth + gap
        let count = Int(size.width / period)
        let midY = size.height / 2
        let maxHalf = size.height / 2 - 4
        let samples = history.suffix(count)
        let offset = count - samples.count
        for (i, value) in samples.enumerated() {
            let index = offset + i
            let x = CGFloat(index) * period + gap / 2
            let half = max(1.2, CGFloat(value) * maxHalf)
            let rect = CGRect(x: x, y: midY - half, width: barWidth, height: half * 2)
            let fade = min(1, Double(index) / Double(max(count / 4, 1)))
            gc.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(.white.opacity(0.35 + 0.55 * fade)))
        }
        if offset > 0 {
            for index in stride(from: 0, to: offset, by: 3) {
                let x = CGFloat(index) * period + gap / 2
                gc.fill(Path(ellipseIn: CGRect(x: x, y: midY - 1, width: 2, height: 2)), with: .color(.white.opacity(0.25)))
            }
        }
    }
}

/// The full indicator while you speak, as in the first Speek: a dark glass panel with
/// the live waveform on top and, below a hairline, where you are dictating plus Stop
/// and Cancel with their keys.
struct FullIndicator: View {
    @ObservedObject var controller: DictationController

    static let width: CGFloat = 420
    static let height: CGFloat = 112

    private var stopTokens: [String] {
        ShortcutStore.shortcut(for: .primaryRecording)?.displayTokens ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            RollingWaveformView(recorder: controller.recorder)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(height: Self.height - 40)
                .accessibilityElement()
                .accessibilityLabel("Listening")
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                Text(caption)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 10)
                KeyHintButton(title: "Stop", keys: stopTokens) { controller.toggleFromMenu() }
                KeyHintButton(title: "Cancel", keys: ["esc"]) { controller.cancel() }
            }
            .padding(.horizontal, 14)
            .frame(height: 39)
        }
        .frame(width: Self.width, height: Self.height)
        .glassEffect(.regular.tint(Color.black.opacity(0.62)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.35), radius: 24, x: 0, y: 10)
    }

    private var caption: String {
        let app = controller.appName
        let base = app.isEmpty ? "Listening" : "Dictating into \(app)"
        return controller.handsFree ? base + ", hands-free" : base
    }
}

/// "Stop [fn]": a quiet label with its keys as small caps. Presses scale to 0.96.
private struct KeyHintButton: View {
    let title: String
    let keys: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.75))
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    Text(key)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(minWidth: 20)
                        .padding(.horizontal, 4)
                        .frame(height: 20)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.14)))
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(title)
    }
}
