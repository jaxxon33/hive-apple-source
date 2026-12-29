import SwiftUI
#if HIVE2 && os(macOS)
import AppKit
#endif
#if HIVE2 && os(iOS)
import UIKit
#endif

/// Native selection on iOS supports copying a few words as well as a whole post.
/// SwiftUI Text's selection menu copies only the whole view on iOS 26 and earlier.
struct MessageBody: View {
    let text: AttributedString
    var body: some View {
        #if HIVE2 && os(iOS)
        SelectableMessageText(text: text)
        #elseif HIVE2 && os(macOS)
        Text(text).textSelection(.enabled)
        #else
        Text(text)
        #endif
    }
}

#if HIVE2 && os(iOS)
private struct SelectableMessageText: UIViewRepresentable {
    let text: AttributedString
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 17

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var rendered: (AttributedString, CGFloat)?
        var openURL: OpenURLAction?

        /// UITextView opens links itself; thread links must go through Hive's own handler.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content, NeedsYouLink.rootId(from: url) != nil, let openURL else { return defaultAction }
            return UIAction { _ in openURL(url) }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.openURL = context.environment.openURL
        // Redraws while scrolling must not rebuild unchanged text.
        if let rendered = context.coordinator.rendered, rendered.0 == text, rendered.1 == fontSize { return }
        context.coordinator.rendered = (text, fontSize)
        let result = NSMutableAttributedString(string: "")
        for run in text.runs {
            let characters = String(text[run.range].characters)
            var font = UIFont.systemFont(ofSize: fontSize)
            if let intent = run.inlinePresentationIntent {
                var traits: UIFontDescriptor.SymbolicTraits = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                if intent.contains(.code) { font = .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
                    font = UIFont(descriptor: descriptor, size: fontSize)
                }
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: run.foregroundColor.map { UIColor($0) } ?? UIColor.label
            ]
            if let link = run.link { attributes[.link] = link }
            result.append(NSAttributedString(string: characters, attributes: attributes))
        }
        // Polling must not reset an active selection when the post hasn't changed.
        if view.attributedText != result { view.attributedText = result }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}
#endif

#if HIVE2 && (os(iOS) || os(macOS))
/// Copies the whole post as written. Shows a tick for a moment after copying.
struct CopyMessageButton: View {
    let text: String
    let id: String
    @State private var copied = false

    var body: some View {
        Button {
            #if os(iOS)
            UIPasteboard.general.string = text
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #endif
            copied = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(.secondary)
                .frame(minWidth: 32, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : "Copy message")
        .accessibilityIdentifier("copy-message-\(id)")
    }
}
#endif
