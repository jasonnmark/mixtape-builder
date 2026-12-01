import SwiftUI
import UIKit

/// Text on the ruled request paper. Every line is exactly one rule tall,
/// and scrolling always lands on a whole line so words stay on the rules.
struct RequestPaperText: UIViewRepresentable {
    @Binding var text: String
    var editable: Bool
    @Binding var focused: Bool
    var font: UIFont
    var linePitch: CGFloat
    var color: UIColor
    var tint: UIColor

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SnappingTextView {
        let v = SnappingTextView()
        v.pitch = linePitch
        v.backgroundColor = .clear
        v.textContainerInset = .zero
        v.textContainer.lineFragmentPadding = 0
        v.showsVerticalScrollIndicator = false
        v.delegate = context.coordinator
        v.typingAttributes = attributes
        v.tintColor = tint
        v.accessibilityLabel = "Mixtape request"
        let bar = UIToolbar()
        bar.items = [UIBarButtonItem(systemItem: .flexibleSpace),
                     UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak v] _ in
                         v?.resignFirstResponder()
                     })]
        bar.sizeToFit()
        v.inputAccessoryView = bar
        return v
    }

    func updateUIView(_ v: SnappingTextView, context: Context) {
        context.coordinator.parent = self
        if v.text != text {
            v.attributedText = NSAttributedString(string: text, attributes: attributes)
            // Follow live dictation to the newest line.
            if !v.isFirstResponder { v.scrollToEnd() }
        }
        v.isEditable = editable
        if focused, editable, !v.isFirstResponder {
            DispatchQueue.main.async { v.becomeFirstResponder() }
        } else if !focused, v.isFirstResponder {
            DispatchQueue.main.async { v.resignFirstResponder() }
        }
    }

    /// Fixed line height; glyphs sit on the bottom of each line box (the rule).
    private var attributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = linePitch
        p.maximumLineHeight = linePitch
        return [.font: font, .foregroundColor: color, .paragraphStyle: p]
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RequestPaperText
        init(_ parent: RequestPaperText) { self.parent = parent }

        func textViewDidChange(_ v: UITextView) {
            if parent.text != v.text { parent.text = v.text }
        }
        func textViewDidBeginEditing(_ v: UITextView) { if !parent.focused { parent.focused = true } }
        func textViewDidEndEditing(_ v: UITextView) { if parent.focused { parent.focused = false } }

        func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
            guard let v = s as? SnappingTextView else { return }
            target.pointee.y = v.snapped(target.pointee.y)
        }
    }
}

/// Rounds every vertical scroll position to a whole line.
final class SnappingTextView: UITextView {
    var pitch: CGFloat = 27

    func snapped(_ y: CGFloat) -> CGFloat {
        let maxY = max(0, contentSize.height - bounds.height)
        let lastLine = (maxY / pitch).rounded(.up) * pitch
        return min(max(0, (y / pitch).rounded() * pitch), lastLine)
    }

    func scrollToEnd() {
        let maxY = max(0, contentSize.height - bounds.height)
        super.setContentOffset(CGPoint(x: 0, y: snapped(maxY)), animated: false)
    }

    // Caret-follow scrolls land mid-line; push them onto the grid.
    override func setContentOffset(_ offset: CGPoint, animated: Bool) {
        super.setContentOffset(CGPoint(x: offset.x, y: isDragging ? offset.y : snapped(offset.y)),
                               animated: animated)
    }

    override var contentOffset: CGPoint {
        didSet {
            guard !isDragging, !isDecelerating else { return }
            let y = snapped(contentOffset.y)
            if abs(y - contentOffset.y) > 0.5 { super.contentOffset = CGPoint(x: contentOffset.x, y: y) }
        }
    }
}
