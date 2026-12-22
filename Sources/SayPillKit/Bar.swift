import AppKit
import Combine
import SwiftUI

/// What the bar shows. It follows the controller, but only changes once the window has room for the new size.
@MainActor
final class BarStage: ObservableObject {
    @Published var phase: DictationController.Phase
    init(_ phase: DictationController.Phase) { self.phase = phase }
}

public struct BarView: View {
    @ObservedObject private var stage: BarStage
    @ObservedObject var controller: DictationController
    @ObservedObject var settings: Settings
    var openSettings: () -> Void
    @State private var hovering = false

    public init(controller: DictationController, openSettings: @escaping () -> Void = {}) {
        self.init(controller: controller, stage: BarStage(controller.phase), openSettings: openSettings)
    }
    init(controller: DictationController, stage: BarStage, openSettings: @escaping () -> Void) {
        self.stage = stage; self.controller = controller; settings = controller.settings; self.openSettings = openSettings
    }

    static func size(for phase: DictationController.Phase) -> CGSize {
        switch phase {
        case .idle: return CGSize(width: 72, height: 32)
        case .recording(let free): return CGSize(width: free ? 190 : 130, height: 44)
        case .working: return CGSize(width: 130, height: 44)
        case .preparing: return CGSize(width: 270, height: 44)
        case .message: return CGSize(width: 400, height: 44)
        case .pasteYourself: return CGSize(width: 392, height: 44)
        }
    }

    /// One pill for everything, so it can grow and shrink between states.
    public var body: some View {
        let idle = stage.phase == .idle, size = Self.size(for: stage.phase)
        let pill = idle ? CGSize(width: hovering ? 60 : 42, height: hovering ? 24 : 9) : CGSize(width: size.width - 6, height: size.height - 6)
        ZStack(alignment: .bottom) {
            ZStack {
                Capsule().fill(idle && !hovering ? Color(white: 0.5).opacity(0.22) : .black.opacity(0.92))  // grey stays see-through on dark backgrounds too
                content.frame(width: size.width - 6, height: size.height - 6).transition(.opacity)
            }
            .frame(width: pill.width, height: pill.height)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(idle && !hovering ? 0.14 : 0.22), lineWidth: 1))
            .padding(.bottom, (size.height - pill.height) / 2)
            if idle {
                Button(action: controller.barClicked) { Color.clear.frame(width: size.width, height: size.height).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Start dictation")
                    .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
                    .help("Click to dictate hands-free, or hold \(settings.trigger.label)")
            }
        }
        .onChange(of: idle) { _, idle in if !idle { hovering = false } }
        .contextMenu {
            LanguagePicker(settings: settings)
            Picker("Speech model", selection: $settings.modelID) { ForEach(SpeechModel.all.filter(\.isInstalled)) { Text($0.name).tag($0.id) } }
            Divider()
            Button(settings.showBar ? "Hide When Not in Use" : "Always Show") { settings.showBar.toggle() }
            Button("Settings…", action: openSettings)
        }
        .frame(minWidth: size.width, maxWidth: .infinity, minHeight: size.height, maxHeight: .infinity, alignment: .bottom)
    }

    @ViewBuilder private var content: some View {
        switch stage.phase {
        case .idle:
            Image(systemName: "mic.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).opacity(hovering ? 1 : 0)
        case .recording(let free):
            pill {
                if free { round("xmark", .white.opacity(0.18), "Discard", controller.cancelClicked) }
                Waveform(meter: controller.meter).frame(maxWidth: .infinity)
                if free { round("stop.fill", .red, "Stop and insert", controller.barClicked) }
            }
        case .working:
            pill { Dots() }
        case .preparing:
            pill { ProgressView().controlSize(.small).colorScheme(.dark); label("Preparing the speech model…") }
        case .message(let text):
            pill { label(text) }
        case .pasteYourself(let text):
            pill {
                Image(systemName: "doc.on.clipboard").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8)).padding(.leading, 6)
                label(text)
                HStack(spacing: 3) { keycap("⌘"); keycap("V") }.accessibilityElement(children: .ignore).accessibilityLabel("Command V")
                Spacer(minLength: 0)
                Countdown(ends: controller.noticeEnds, total: DictationController.pasteNoteSeconds) { round("xmark", .white.opacity(0.18), "Dismiss", controller.dismissNotice) }
            }
        }
    }

    private func pill<C: View>(@ViewBuilder _ inner: () -> C) -> some View {
        HStack(spacing: 8, content: inner).padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
    }
    private func keycap(_ key: String) -> some View {
        Text(key).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(width: 21, height: 21)
            .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.22)))
    }
    private func round(_ icon: String, _ fill: Color, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 26, height: 26).background(Circle().fill(fill))
                .frame(width: 38, height: 38).contentShape(Rectangle())  // clicks next to the circle count too
        }.buttonStyle(.plain).padding(-6).accessibilityLabel(name).help(name)
    }
}

/// Seconds left, and a ring around the button that runs down with them.
struct Countdown<B: View>: View {
    let ends: Date, total: Double
    @ViewBuilder let button: B

    static func left(until ends: Date, at now: Date, total: Double) -> (seconds: Int, share: Double) {
        let left = min(max(ends.timeIntervalSince(now), 0), total)
        return (max(1, Int(left.rounded(.up))), left / total)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { time in
            let left = Self.left(until: ends, at: time.date, total: total)
            HStack(spacing: 7) {
                Text("\(left.seconds)").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                    .accessibilityLabel("Disappears in \(left.seconds) seconds")
                button.overlay {
                    Circle().trim(from: 0, to: left.share).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(1).allowsHitTesting(false)
                }
            }
        }
    }
}

struct Waveform: View {
    @ObservedObject var meter: LevelMeter
    var body: some View {
        HStack(spacing: 3) {
            ForEach(meter.levels.indices, id: \.self) { i in
                Capsule().fill(.white).frame(width: 3, height: 3 + 16 * CGFloat(meter.levels[i]))
            }
        }.animation(.linear(duration: 0.08), value: meter.levels).accessibilityLabel("Listening")
    }
}

private struct Dots: View {
    var body: some View {
        TimelineView(.animation) { time in
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = sin(time.date.timeIntervalSinceReferenceDate * 7 - Double(i) * 0.9)
                    Circle().fill(.white).frame(width: 6, height: 6).opacity(0.35 + 0.65 * max(0, wave))
                }
            }
        }.accessibilityLabel("Transcribing")
    }
}

private final class FirstClickView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Floats above everything on every space and never takes keyboard focus.
@MainActor
final class BarPanel {
    let panel: NSPanel
    private let controller: DictationController
    private var bag = Set<AnyCancellable>()
    private var screen: NSScreen?
    private let stage: BarStage
    private var room = CGSize.zero
    private var changes = 0
    private static let duration = 0.22
    /// People who turned on "Reduce motion" see the new size at once.
    var reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(controller: DictationController, openSettings: @escaping () -> Void) {
        self.controller = controller
        stage = BarStage(.idle)
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.hidesOnDeactivate = false; panel.becomesKeyOnlyIfNeeded = true
        let view = FirstClickView(rootView: BarView(controller: controller, stage: stage, openSettings: openSettings))
        view.sizingOptions = []
        panel.contentView = view
        // @Published announces a change before it happens. Resizing at that moment would draw the old state, so wait for the new one.
        controller.$phase.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        controller.settings.$showBar.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.screen = nil; self?.refresh() }.store(in: &bag)
    }

    private func refresh() { update(controller.phase) }

    /// The window first grows to fit both sizes, then the pill animates inside it, then the window shrinks to fit.
    private func update(_ phase: DictationController.Phase) {
        let hide = phase == .idle && !controller.settings.showBar
        if hide, !panel.isVisible { return }
        if screen == nil || phase == .recording(handsFree: false) {
            screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        }
        let size = BarView.size(for: phase)
        changes += 1
        let mine = changes, animated = phase != stage.phase && !reduceMotion()
        place(CGSize(width: max(size.width, room.width), height: max(size.height, room.height)))
        if !hide { panel.orderFrontRegardless() }
        withAnimation(animated ? .smooth(duration: Self.duration) : nil) { stage.phase = phase }
        Task {
            if animated { try? await Task.sleep(for: .seconds(Self.duration + 0.05)) }
            guard mine == changes else { return }
            place(size)
            if hide { panel.orderOut(nil) }
        }
    }

    private func place(_ size: CGSize) {
        guard let area = screen?.visibleFrame else { return }
        room = size
        panel.setFrame(NSRect(x: (area.midX - size.width / 2).rounded(), y: area.minY + 8, width: size.width, height: size.height), display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
    }
}
