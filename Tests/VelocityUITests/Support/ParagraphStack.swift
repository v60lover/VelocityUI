// ParagraphStack.swift

import Foundation
@_spi(Diagnostics) @testable import VelocityUI

/// Test helper: one `TextNode` per blank-line-separated paragraph, stacked vertically. A line
/// starting with `## ` becomes a bold title. Stands in for a multi-block chat answer.
func paragraphStack(_ text: String, spacing: CGFloat = 8) -> VStackNode {
    let paragraphs = text.components(separatedBy: "\n\n").filter { !$0.isEmpty }
    return VStackNode(alignment: .leading, spacing: spacing) {
        for (index, paragraph) in paragraphs.enumerated() {
            if paragraph.hasPrefix("## ") {
                TextNode(String(paragraph.dropFirst(3)), font: VFontDescriptor(size: 24, weight: VFontDescriptor.boldWeight), blockID: BlockID("p\(index)"))
            } else {
                TextNode(paragraph, blockID: BlockID("p\(index)"))
            }
        }
    }
}
