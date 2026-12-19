import SwiftUI

/// Shows the text the app in front has focused, read back over accessibility,
/// with its caret and selection. Apps that expose no text (Terminal, canvases)
/// fall back to an echo of what Keyboard itself typed.
///
/// Either way it is a mirror, not a text field: keystrokes go straight to the
/// app in front, and the panel never takes focus, so there is nothing here to
/// edit.
public struct InputBar: View {
    @EnvironmentObject private var controller: KeyboardController
    private let spokenWord: NSRange?

    /// - Parameter spokenWord: during speech, the UTF-16 range of the current
    ///   word in the text of the bar.
    public init(spokenWord: NSRange? = nil) {
        self.spokenWord = spokenWord
    }

    public var body: some View {
        HStack(spacing: Metrics.Input.spacing) {
            line
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(controller.input.isEmpty ? "empty" : controller.input.text)

            if case .local(let text) = controller.input, !text.isEmpty {
                Button {
                    controller.clearEcho()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Typography.inputIcon)
                        .foregroundStyle(Color(Tokens.dualSecondary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear typed text")
            }
        }
        .padding(.horizontal, Metrics.Input.horizontalPadding)
        .frame(width: Metrics.keyboardWidth, height: Metrics.Input.height)
        .background(
            RoundedRectangle(cornerRadius: Metrics.Input.cornerRadius, style: .continuous)
                .fill(Color(Tokens.key))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.Input.cornerRadius, style: .continuous)
                .strokeBorder(Color(Tokens.strokeStandard), lineWidth: 1)
        )
        // The bar contains its elements, so Switch Control reaches the clear
        // button. A combined element hides the button.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Input bar")
    }

    /// The leading symbol and the text, read as one element.
    private var line: some View {
        HStack(spacing: Metrics.Input.spacing) {
            Image(systemName: leadingSymbol)
                .font(Typography.inputIcon)
                .foregroundStyle(Color(Tokens.labelSecondary))

            if let spokenWord, !controller.input.isEmpty {
                SpokenText(controller.input.text, word: spokenWord)
                Spacer(minLength: 0)
            } else {
                mirror
            }
        }
    }

    /// The field with its caret and selection, the echo, or the notice of a
    /// hidden field.
    @ViewBuilder
    private var mirror: some View {
        switch controller.input {
        case .secure:
            Text(
                controller.isFieldPrivate
                    ? "Private text in this field. The keyboard does not show it."
                    : "Password field — hidden")
                .font(Typography.inputPlaceholder)
                .foregroundStyle(Color(Tokens.dualSecondary))
            Spacer(minLength: 0)
        case .local(let text):
            HStack(spacing: Metrics.Input.caretGap) {
                Line(text)
                    .truncationMode(.head)
                Caret(resetKey: text)
                    .fixedSize()
                Spacer(minLength: 0)
            }
        case .mirrored(let text, let caret, let selectionLength):
            // A field of many lines, such as a Markdown editor, shows only
            // the line of the caret.
            let parts = InputMirror.caretLine(text, caret: caret, selectionLength: selectionLength)
            HStack(spacing: 0) {
                Line(parts.before)
                    .truncationMode(.head)
                    .layoutPriority(1)
                if parts.selected.isEmpty {
                    Caret(resetKey: "\(caret):\(text.utf16.count):\(parts.before.suffix(1))")
                        .fixedSize()
                        .layoutPriority(2)
                } else {
                    Line(parts.selected)
                        .background(Color(Tokens.selection))
                        .layoutPriority(1)
                }
                Line(parts.after)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
        }
    }

    private var leadingSymbol: String {
        switch controller.input {
        case .secure: "lock.fill"
        case .mirrored: "text.cursor"
        case .local: "magnifyingglass"
        }
    }

    private var accessibilityLabel: String {
        switch controller.input {
        case .secure: controller.isFieldPrivate ? "Private text" : "Password field"
        case .mirrored: controller.frontmostAppName.map { "Text in \($0)" } ?? "Text in the app in front"
        case .local: "Typed text"
        }
    }
}

/// One run of the mirrored line — same type on every side of the caret.
private struct Line: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(Typography.inputText)
            .foregroundStyle(Color(Tokens.keyText))
            .lineLimit(1)
    }
}

/// A blinking caret, held still when the user has asked for reduced motion.
/// Resets to solid visible whenever `resetKey` changes so typing and caret
/// moves keep the caret visible.
private struct Caret: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = true
    let resetKey: String

    var body: some View {
        Rectangle()
            .fill(Color(Tokens.keyText))
            .frame(width: Metrics.Input.caret.width, height: Metrics.Input.caret.height)
            .opacity(visible ? 1 : 0)
            .onAppear { startBlink() }
            .onChange(of: resetKey) { startBlink() }
            .accessibilityHidden(true)
    }

    private func startBlink() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { visible = true }
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: Metrics.Input.caretBlink).repeatForever()) { visible = false }
    }
}
