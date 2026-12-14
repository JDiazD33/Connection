import AppKit
import Combine
import SwiftUI

/// Shows the translation and the answer right under the camera, the way Textream does: a borderless
/// panel that never takes focus and sits above every app and Space, including a full-screen Zoom.
/// The panel is exactly as big as the text, so it only catches clicks on itself: drag it to move it,
/// pull the white line to make it taller, pull a side to make it wider. Dragged back to the top edge,
/// it hangs from the camera again.
@MainActor
final class CameraOverlay {
    enum Edge { case left, right }

    private var panel: NSPanel?
    private let layout = OverlayLayout()
    private weak var model: AssistantModel?
    private var subscriptions: Set<AnyCancellable> = []
    private var islandHeight: CGFloat = 40
    private var drag: (mouse: CGPoint, origin: CGPoint)?
    private var resize: (mouse: CGPoint, width: Double, height: Double)?
    private var heightAtStart: Double?

    func bind(to model: AssistantModel) {
        self.model = model
        // objectWillChange fires before the change lands, so the update runs on the next turn of the main queue.
        model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.place() } }
            .store(in: &subscriptions)
    }

    private func refresh() {
        guard let model else { return }
        guard model.overlayVisible else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel(for: model)
        let sharing: NSWindow.SharingType = model.hideFromCapture ? .none : .readOnly
        if panel.sharingType != sharing { panel.sharingType = sharing }
        place()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Hangs the panel from the top edge of the camera screen, or puts it where it was dragged.
    private func place() {
        guard let panel, let model, let screen = Self.cameraScreen() else { return }
        let width = CGFloat(model.overlayWidth)
        let height = max(islandHeight, 24)
        var frame: NSRect
        if let top = model.overlayFloatingTop, NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(top) }) {
            frame = NSRect(x: (top.x - width / 2).rounded(), y: top.y - height, width: width, height: height)
            if layout.docked { layout.docked = false }
        } else {
            let x = screen.frame.midX - width / 2 + CGFloat(model.overlayDockOffset)
            frame = NSRect(x: x.rounded(), y: screen.frame.maxY - height, width: width, height: height)
            if !layout.docked { layout.docked = true }
        }
        // On a MacBook with a notch the text starts below it; elsewhere it starts at the very top,
        // as close to the camera as the screen allows.
        let inset = layout.docked ? screen.safeAreaInsets.top : 0
        if layout.topInset != inset { layout.topInset = inset }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if panel.hasShadow == layout.docked { panel.hasShadow = !layout.docked }
    }

    private func makePanel(for model: AssistantModel) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 120),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let host = FirstClickHostingView(rootView: CameraOverlayView(
            model: model, follower: model.follower, layout: layout, overlay: self
        ))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        return panel
    }

    // MARK: - Called by the view

    func islandResized(_ height: CGFloat) {
        guard abs(height - islandHeight) > 0.5 else { return }
        islandHeight = height
        place()
    }

    func moveChanged() {
        guard let panel, let model, let screen = Self.cameraScreen() else { return }
        let mouse = NSEvent.mouseLocation
        if drag == nil { drag = (mouse, panel.frame.origin) }
        guard let drag else { return }
        let origin = CGPoint(x: drag.origin.x + mouse.x - drag.mouse.x, y: drag.origin.y + mouse.y - drag.mouse.y)
        let size = panel.frame.size
        if screen.frame.maxY - (origin.y + size.height) < 28 {
            // Close to the top edge: hang from it again, centered under the camera when close to the middle.
            var offset = origin.x + size.width / 2 - screen.frame.midX
            if abs(offset) < 40 { offset = 0 }
            model.overlayFloatingTop = nil
            model.overlayDockOffset = Double(offset)
        } else {
            model.overlayFloatingTop = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height)
        }
        place()
    }

    /// The white line: `translation` is how far it was dragged down since the drag began. The panel
    /// keeps its top edge in place, so the drag can be measured in the panel's own coordinates.
    func resizeHeight(by translation: CGFloat) {
        guard let model else { return }
        let start = heightAtStart ?? model.overlayTextHeight
        heightAtStart = start
        model.overlayTextHeight = min(max(start + Double(translation), 30), 600)
    }

    /// The sides change the width around the center, so the panel's edges move; measure on screen.
    func resizeChanged(_ edge: Edge) {
        guard let model else { return }
        let mouse = NSEvent.mouseLocation
        if resize == nil { resize = (mouse, model.overlayWidth, model.overlayTextHeight) }
        guard let resize else { return }
        let direction: Double = edge == .right ? 1 : -1
        model.overlayWidth = min(max(resize.width + 2 * direction * Double(mouse.x - resize.mouse.x), 360), 1_000)
        place()
    }

    func gestureEnded() {
        drag = nil
        resize = nil
        heightAtStart = nil
    }

    func dock() {
        guard let model else { return }
        model.overlayFloatingTop = nil
        model.overlayDockOffset = 0
        place()
    }

    /// The built-in display holds the MacBook camera. Without one, the main display is used.
    static func cameraScreen() -> NSScreen? {
        NSScreen.screens.first(where: \.isBuiltIn) ?? NSScreen.screens.first
    }
}

@MainActor
final class OverlayLayout: ObservableObject {
    @Published var topInset: CGFloat = 0
    @Published var docked = true
}

/// Lets the first click act right away (drag, button), without bringing the app forward first.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private extension NSScreen {
    var isBuiltIn: Bool {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(number.uint32Value) != 0
    }
}

private struct CameraOverlayView: View {
    @ObservedObject var model: AssistantModel
    @ObservedObject var follower: SpeechFollower
    @ObservedObject var layout: OverlayLayout
    let overlay: CameraOverlay
    @GestureState private var resizing = false

    private var size: CGFloat { CGFloat(model.overlayFontSize) }
    private var textHeight: CGFloat { CGFloat(model.overlayTextHeight) }
    private var shown: Suggestion? {
        model.suggestion ?? ((model.showingSettings || model.previewingOverlay) && !model.isThinking
            ? AssistantModel.sampleSuggestion : nil)
    }
    private var questionVisible: Bool {
        model.questionDisplay.overlay.isVisible(expired: model.questionExpired)
    }
    private var following: Bool {
        model.voiceFollow && !follower.words.isEmpty && follower.words.joined(separator: " ") == model.suggestion?.answer
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var body: some View {
        island
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { overlay.islandResized($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var island: some View {
        VStack(spacing: 6) {
            header
            if let shown {
                VStack(spacing: 0) {
                    if !shown.translation.isEmpty {
                        QuestionBlock(visible: questionVisible) {
                            Text(shown.translation)
                                .font(.system(size: (size * 0.7).rounded()))
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(following ? 2 : 3)
                                .padding(.bottom, 6)
                        }
                    }
                    if following {
                        phrases
                    } else if !shown.answer.isEmpty {
                        fullAnswer(shown.answer)
                    }
                }
            }
            if model.voiceFollow, let problem = follower.problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            if shown != nil { handle }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, layout.docked ? layout.topInset + 4 : 8)
        .padding(.bottom, shown == nil ? 8 : 0)
        .padding(.horizontal, 30)
        .background(background)
        .overlay(alignment: .leading) { sideHandle(.left) }
        .overlay(alignment: .trailing) { sideHandle(.right) }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { _ in overlay.moveChanged() }
                .onEnded { _ in overlay.gestureEnded() }
        )
    }

    @ViewBuilder
    private var background: some View {
        if layout.docked {
            CameraIsland().fill(.black)
        } else {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.black)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)))
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Group {
                if layout.docked {
                    Color.clear
                } else {
                    circleButton("arrow.up.to.line", tint: .white.opacity(0.7), help: "Volver bajo la cámara") {
                        overlay.dock()
                    }
                }
            }
            .frame(width: 20, height: 20)
            Spacer(minLength: 0)
            Circle()
                .fill(dot)
                .frame(width: 6, height: 6)
            Text(headline)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
            circleButton(model.voiceFollow ? "mic.fill" : "mic.slash.fill",
                         tint: model.voiceFollow ? (follower.listening ? .yellow : .white.opacity(0.85)) : .white.opacity(0.5),
                         help: model.voiceFollow ? "Mostrar la respuesta completa" : "Seguir mi voz frase por frase") {
                model.voiceFollow.toggle()
            }
        }
        .frame(height: 20)
    }

    private func circleButton(_ symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .background(.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// The whole answer in a text area of the height the white line sets. A long answer first gets
    /// a slightly smaller font, and only scrolls if it still does not fit.
    private func fullAnswer(_ answer: String) -> some View {
        ViewThatFits(in: .vertical) {
            answerText(answer, size: size)
            answerText(answer, size: (size * 0.85).rounded())
            answerText(answer, size: (size * 0.72).rounded())
            ScrollView(.vertical, showsIndicators: false) {
                answerText(answer, size: (size * 0.72).rounded())
            }
        }
        .frame(height: textHeight, alignment: .top)
        .clipped()
    }

    private func answerText(_ answer: String, size: CGFloat) -> some View {
        Text(answer)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .lineSpacing(size * 0.2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// Voice mode: the phrase being read, with the words already said dimmed, and as many of the
    /// next phrases as the text area holds. A click moves on by hand.
    private var phrases: some View {
        let characters = max(16, Int((CGFloat(model.overlayWidth) - 60) / (size * 0.52)))
        let ranges = SpeechFollower.phrases(follower.words, maxCharacters: characters)
        let current = ranges.firstIndex { $0.contains(follower.position) } ?? max(0, ranges.count - 1)
        let lines = max(1, Int((textHeight + 2) / (size * 1.3)))
        return VStack(spacing: 2) {
            ForEach(current..<min(current + lines, ranges.count), id: \.self) { index in
                phraseText(ranges[index]).opacity(index == current ? 1 : 0.45)
            }
        }
        .frame(height: textHeight, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture {
            let next = ranges.indices.contains(current + 1) ? ranges[current + 1].lowerBound : follower.words.count
            follower.jump(to: next)
        }
        .help("Clic para pasar a la siguiente frase")
    }

    private func phraseText(_ range: Range<Int>) -> some View {
        var text = AttributedString()
        for index in range {
            var word = AttributedString(follower.words[index] + (index < range.upperBound - 1 ? " " : ""))
            word.foregroundColor = index < follower.position ? Color.white.opacity(0.32) : Color.white
            text += word
        }
        return Text(text)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
    }

    /// The white line, like Textream's: drag it down for a taller text area, up for a shorter one.
    /// It brightens while it is being dragged.
    private var handle: some View {
        Capsule()
            .fill(.white.opacity(resizing ? 0.85 : 0.35))
            .frame(width: resizing ? 52 : 40, height: 4)
            .frame(maxWidth: .infinity)
            .frame(height: 14)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($resizing) { _, state, _ in state = true }
                    .onChanged { value in overlay.resizeHeight(by: value.translation.height) }
                    .onEnded { _ in overlay.gestureEnded() }
            )
            .onHover { inside in inside ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
            .help("Arrastra para cambiar el alto")
    }

    /// Invisible strips on both sides that change the width.
    private func sideHandle(_ edge: CameraOverlay.Edge) -> some View {
        Color.clear
            .frame(width: 10)
            .contentShape(Rectangle())
            .padding(.horizontal, layout.docked ? 12 : 0)
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { _ in overlay.resizeChanged(edge) }
                    .onEnded { _ in overlay.gestureEnded() }
            )
            .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
    }

    /// What the other person is saying right now; the dot turns orange while an answer is on its way.
    private var headline: String {
        if model.phase == .connecting { return "Conectando…" }
        if model.reconnecting { return "Reconectando… el audio queda en espera" }
        if model.questionDisplay.overlay != .hidden, !model.liveTranscript.isEmpty { return model.liveTranscript }
        if questionVisible, let shown { return shown.question }
        if model.isThinking { return "Preparando respuesta…" }
        if model.phase == .listening { return "Escuchando" }
        return model.showingSettings || model.demonstration || model.suggestion == nil ? "Vista previa" : "Connection"
    }

    private var dot: Color {
        if model.isThinking { return .orange }
        switch model.phase {
        case .listening: return model.reconnecting ? .yellow : .green
        case .connecting, .stopping: return .yellow
        case .idle: return .gray
        }
    }
}

/// The black shape that hangs from the top edge: curved "shoulders" that blend into the bezel
/// and round bottom corners, like a Dynamic Island grown out of the camera.
private struct CameraIsland: Shape {
    var shoulder: CGFloat = 12
    var radius: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        let s = min(shoulder, rect.width / 4, rect.height / 2)
        let r = max(0, min(radius, rect.height - s, (rect.width - 2 * s) / 2))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - s, y: rect.minY + s),
                          control: CGPoint(x: rect.maxX - s, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - s, y: rect.maxY - r))
        path.addArc(tangent1End: CGPoint(x: rect.maxX - s, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.maxX - s - r, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: rect.minX + s + r, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX + s, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX + s, y: rect.maxY - r), radius: r)
        path.addLine(to: CGPoint(x: rect.minX + s, y: rect.minY + s))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                          control: CGPoint(x: rect.minX + s, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
