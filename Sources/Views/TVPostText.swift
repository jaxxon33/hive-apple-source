#if os(tvOS)
import SwiftUI
import UIKit

/// Native tvOS text scrolling keeps the entire post in one focusable surface.
struct TVPostText: UIViewRepresentable {
    let text: AttributedString

    func makeUIView(context: Context) -> UITextView {
        let view = RemotePostTextView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        view.isSelectable = true
        view.isScrollEnabled = true
        view.showsVerticalScrollIndicator = true
        view.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 32, right: 24)
        view.accessibilityIdentifier = "full-post-text"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        var styled = text
        styled.font = .preferredFont(forTextStyle: .body)
        styled.foregroundColor = UIColor.white
        // Apply UIKit defaults first, then preserve Markdown and mention styling.
        let body = NSMutableAttributedString(styled)
        let original = NSAttributedString(text)
        original.enumerateAttributes(in: NSRange(location: 0, length: original.length)) { attributes, range, _ in
            body.addAttributes(attributes, range: range)
        }
        var offset = 0
        for run in text.runs {
            let length = String(text[run.range].characters).utf16.count
            if let color = run.swiftUI.foregroundColor {
                body.addAttribute(.foregroundColor, value: UIColor(color), range: NSRange(location: offset, length: length))
            }
            offset += length
        }
        guard view.attributedText != body else { return }
        view.attributedText = body
        view.setContentOffset(.zero, animated: false)
    }
}
/// The clickpad arrows scroll the same surface as touch swipes. Keep Back in
/// the responder chain so it returns to the selected message in the thread.
private final class RemotePostTextView: UITextView {
    override var canBecomeFocused: Bool { true }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let vertical = presses.filter { $0.type == .upArrow || $0.type == .downArrow }
        guard let press = vertical.first else {
            super.pressesBegan(presses, with: event)
            return
        }
        let step = bounds.height * 0.7
        let maximum = max(0, contentSize.height - bounds.height + adjustedContentInset.bottom)
        let y = min(maximum, max(0, contentOffset.y + (press.type == .downArrow ? step : -step)))
        setContentOffset(CGPoint(x: 0, y: y), animated: true)
    }
}
#endif
