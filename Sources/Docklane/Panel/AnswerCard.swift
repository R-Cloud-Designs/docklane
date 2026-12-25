import AppKit
import DocklaneCore
import SwiftUI

/// A question of a linked app on the tile of its window, with a button per choice. The tile grows
/// instead of cutting a word: nobody can answer half a question.
struct AnswerCard: View {
    let question: LinkMark.Question
    let line: String?
    /// `line` is the step of a task that runs, not a question: it changes every second, so it stays on one
    /// row, and only another task makes the choices wait. A stop must never miss.
    var isStep = false
    /// The choice that was sent.
    let answered: Int?
    let fontSize: CGFloat
    /// On the panels at the top and bottom: choices side by side, as wide as they need.
    let isWide: Bool
    /// Beside the caption of a small tile there is no room for two rows.
    var isOneRow = false
    var isByHand: @MainActor (NSEvent?) -> Bool = AnswerCard.isByHand
    let choose: (Int) -> Void
    /// Opens the window.
    let open: () -> Void

    /// Tiles move when windows come and go: a click meant for what was here before is no answer.
    static let rest: Duration = .milliseconds(600)

    @State private var place = CGPoint.zero
    @State private var isReady = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Appearance: Equatable {
        let key: String
        let place: CGPoint
    }

    var body: some View {
        let layout = isOneRow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            if let line {
                Text(verbatim: line)
                    .font(.system(size: fontSize, weight: .semibold))
                    .lineLimit(isStep ? 1 : isWide ? 2 : nil)
                    // Two lines, with some room for wide letters.
                    .frame(idealWidth: isStep ? 200 : isWide ? max(200, CGFloat(line.count) * fontSize * 0.34) : nil, maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: !isWide)
            }
            if isWide {
                HStack(spacing: 5) { choices(wrap: false) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { choices(wrap: false) }
                    VStack(spacing: 4) { choices(wrap: true) }
                }
            }
        }
        .padding(isOneRow ? 6 : 7)
        .background(Plate.veil.opacity(0.6))
        .background(.regularMaterial)
        .onGeometryChange(for: CGPoint.self) { proxy in
            let origin = proxy.frame(in: .global).origin
            return CGPoint(x: origin.x.rounded(), y: origin.y.rounded())
        } action: { place = $0 }
        .task(id: Appearance(key: question.key, place: isStep ? .zero : place)) {
            isReady = false
            try? await Task.sleep(for: Self.rest)
            if !Task.isCancelled { isReady = true }
        }
        .animation(Motion.quick(reduceMotion), value: isReady)
        .animation(Motion.settle(reduceMotion), value: answered)
    }

    private func choices(wrap: Bool) -> some View {
        ForEach(Array(question.choices.enumerated()), id: \.offset) { index, text in
            Button {
                guard isReady, answered == nil else { return }
                if isByHand(NSApp.currentEvent) { choose(index) } else { open() }
            } label: {
                HStack(spacing: 4) {
                    // Not by colour alone.
                    if answered == index { Image(systemName: "checkmark").imageScale(.small) }
                    Text(verbatim: text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: !wrap, vertical: true)
                }
                .font(.system(size: fontSize, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(ChoiceStyle(isChosen: answered == index, isOpen: answered == nil))
            .opacity(answered == nil ? (isReady ? 1 : 0.45) : answered == index ? 1 : 0.35)
        }
    }

    /// Gnomon can click on this screen too, and must not answer its own question: a click that a
    /// program made carries that program's number.
    static func isByHand(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown, let source = event.cgEvent else { return false }
        return source.getIntegerValueField(.eventSourceUnixProcessID) == 0
    }
}

private struct ChoiceStyle: ButtonStyle {
    let isChosen: Bool
    let isOpen: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isLit = isChosen || (isOpen && isHovered)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .foregroundStyle(isLit ? Color.white : .primary)
            .background(shape.fill(isLit ? AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) : AnyShapeStyle(.primary.opacity(0.12))))
            .brightness(configuration.isPressed && isOpen ? -0.12 : 0)
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}
