// TextNode+ReadMore.swift

import Foundation

extension TextNode {
    /// Ends text that exceeds its `lineLimit` with "… " + `text`, tappable like an `.action` node:
    /// a tap reaches `onNodeTap` with `action`. Text that fits shows no token. The app keeps the
    /// expanded state, e.g. `.lineLimit(post.isExpanded ? nil : 3).readMore("more", action: "expand")`.
    /// Call it last: the other text modifiers rebuild the node and drop the token.
    public func readMore<ID: Hashable & Sendable>(
        _ text: String,
        color: VColorDescriptor = VColorDescriptor(red: 0, green: 0.48, blue: 1, alpha: 1),
        action: ID
    ) -> TextNode {
        TextNode(
            content, font: font, color: self.color, lineLimit: lineLimit, lineBreakMode: lineBreakMode,
            underlineStyle: underlineStyle, strikethroughStyle: strikethroughStyle,
            kerning: kerning, lineSpacing: lineSpacing, runs: runs,
            leadingBarColor: leadingBarColor, leadingBarWidth: leadingBarWidth, leadingBarGap: leadingBarGap,
            ruleColor: ruleColor, alignment: alignment, maxWidthFraction: maxWidthFraction,
            blockID: blockID, backgroundChrome: backgroundChrome,
            readMore: ReadMoreToken(text: text, color: color, action: ActionID(action))
        )
    }
}
