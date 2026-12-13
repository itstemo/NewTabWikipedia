import SwiftUI
import UIKit

/// Wrapping display type at a set line height. SwiftUI's `lineSpacing` can
/// only add space, and Spectral's own line box is ~1.5 em: far too open for
/// a headline that wraps. The extension sets the same title at 1.1.
struct HeadlineText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let color: Color
    /// Line height as a multiple of the point size.
    var lineHeight: CGFloat = 1.1
    /// Letter-spacing in em.
    var tracking: CGFloat = 0

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.accessibilityTraits = .header
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let height = (font.pointSize * lineHeight).rounded()
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = height
        paragraph.maximumLineHeight = height
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.hyphenationFactor = 0
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: UIColor(color),
            .kern: tracking * font.pointSize,
            .paragraphStyle: paragraph,
            // Squeezing the line box trims from the top; nudge the glyphs
            // back down so the first line's ascenders sit inside the frame.
            .baselineOffset: (height - font.lineHeight) / 2,
        ])
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = proposal.width ?? UIView.layoutFittingExpandedSize.width
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: proposal.width ?? fit.width, height: ceil(fit.height))
    }
}
