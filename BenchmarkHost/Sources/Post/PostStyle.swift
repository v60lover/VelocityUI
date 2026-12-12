// PostStyle.swift

import UIKit

/// One set of sizes, fonts and colours for every runtime's post cell, so the five cells are the
/// same picture drawn by five engines.
enum PostStyle {
    static let avatarSize: CGFloat = 36
    static let gutter: CGFloat = 10
    static let sideInset: CGFloat = 16
    static let verticalInset: CGFloat = 12
    static let columnSpacing: CGFloat = 6
    static let mediaCorner: CGFloat = 8
    static let gridSpacing: CGFloat = 2
    static let iconSize: CGFloat = 18
    static let actionSpacing: CGFloat = 18
    static let actionInnerSpacing: CGFloat = 4
    static let hairlineHeight: CGFloat = 0.5
    static let actionSymbols = ["heart", "bubble.right", "arrow.2.squarepath", "paperplane"]

    static let bodyFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    static let nameFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
    static let metaFont = UIFont.systemFont(ofSize: 13, weight: .regular)

    static let text = UIColor.black
    static let secondary = UIColor(white: 0.6, alpha: 1)
    static let count = UIColor(white: 0.26, alpha: 1)
    static let link = UIColor(red: 0, green: 0.584, blue: 0.965, alpha: 1)
    static let hairline = UIColor(white: 0, alpha: 0.15)

    /// Width the text column gets inside a cell of `cellWidth`.
    static func columnWidth(cellWidth: CGFloat) -> CGFloat {
        cellWidth - 2 * sideInset - avatarSize - gutter
    }

    /// Counts in the order of `actionSymbols`; the share button shows no count.
    static func actionCounts(_ post: PostItem) -> [Int] {
        [post.likes, post.replies, post.boosts, 0]
    }

    // MARK: - Attributed text for UIKit and Texture

    static func headerAttributed(_ post: PostItem) -> NSAttributedString {
        let s = NSMutableAttributedString(
            string: post.headerText,
            attributes: [.font: bodyFont, .foregroundColor: secondary]
        )
        s.addAttributes([.font: nameFont, .foregroundColor: text],
                        range: NSRange(location: 0, length: post.authorName.utf16.count))
        return s
    }

    static func bodyAttributed(_ post: PostItem) -> NSAttributedString {
        let s = NSMutableAttributedString(
            string: post.body,
            attributes: [.font: bodyFont, .foregroundColor: text]
        )
        for span in post.spans {
            let r = NSRange(location: span.location, length: span.length)
            switch span.kind {
            case .mention, .hashtag, .link: s.addAttribute(.foregroundColor, value: link, range: r)
            case .bold: s.addAttribute(.font, value: HeavyStyle.boldFont, range: r)
            case .italic: s.addAttribute(.font, value: HeavyStyle.italicFont, range: r)
            case .code:
                s.addAttributes([.font: HeavyStyle.codeFont, .foregroundColor: HeavyStyle.codeColor,
                                 .backgroundColor: HeavyStyle.codeFill], range: r)
            }
        }
        return s
    }

    static func countAttributed(_ n: Int) -> NSAttributedString {
        NSAttributedString(string: PostCount.short(n), attributes: [.font: metaFont, .foregroundColor: count])
    }
}

/// Where the 1-4 photos of a post sit. 1 photo keeps its own shape (clamped to 4:5...2:1);
/// 2-4 photos share a 16:9 box: side by side, one tall plus two stacked, or 2x2.
enum PostMediaGrid {
    static func boxAspect(_ media: [PostItem.Media]) -> CGFloat {
        if media.count == 1 { return CGFloat(min(max(media[0].aspectRatio, 0.8), 2)) }
        return 16.0 / 9.0
    }

    static func frames(count: Int, width: CGFloat, aspect: CGFloat) -> [CGRect] {
        let h = (width / aspect).rounded()
        let s = PostStyle.gridSpacing
        let half = (width - s) / 2
        let halfH = (h - s) / 2
        switch count {
        case 1: return [CGRect(x: 0, y: 0, width: width, height: h)]
        case 2: return [CGRect(x: 0, y: 0, width: half, height: h), CGRect(x: half + s, y: 0, width: half, height: h)]
        case 3: return [
            CGRect(x: 0, y: 0, width: half, height: h),
            CGRect(x: half + s, y: 0, width: half, height: halfH),
            CGRect(x: half + s, y: halfH + s, width: half, height: halfH),
        ]
        case 4: return [
            CGRect(x: 0, y: 0, width: half, height: halfH),
            CGRect(x: half + s, y: 0, width: half, height: halfH),
            CGRect(x: 0, y: halfH + s, width: half, height: halfH),
            CGRect(x: half + s, y: halfH + s, width: half, height: halfH),
        ]
        default: return []
        }
    }
}

/// Sizes and fonts the heavy cell adds on top of `PostStyle`.
enum HeavyStyle {
    static let cardSize = CGSize(width: 150, height: 200)
    /// VelocityUI's ShelfNode has a fixed 8 pt gap; the other shelves copy it.
    static let cardSpacing: CGFloat = 8
    static let reactionCount = 10
    static let reactionsPerRow = 5
    static let chipSize = CGSize(width: 56, height: 26)
    static let chipSpacing: CGFloat = 6
    static let chipFill = UIColor(white: 0.94, alpha: 1)

    static let boldFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
    static let italicFont = UIFont.italicSystemFont(ofSize: 15)
    static let codeFamily = "Menlo-Regular"
    static let codeFont = UIFont(name: codeFamily, size: 14) ?? .monospacedSystemFont(ofSize: 14, weight: .regular)
    static let codeColor = UIColor(red: 0.75, green: 0.16, blue: 0.24, alpha: 1)
    static let codeFill = UIColor(white: 0.94, alpha: 1)
    static let chipFont = UIFont.systemFont(ofSize: 12, weight: .regular)
    static let chipCorner: CGFloat = 13

    /// Ten chips in two fixed rows, so no runtime has to flow-wrap them.
    static func reactionRows(_ reactions: [PostItem.Reaction]) -> [[PostItem.Reaction]] {
        stride(from: 0, to: reactions.count, by: reactionsPerRow).map {
            Array(reactions[$0..<min($0 + reactionsPerRow, reactions.count)])
        }
    }

    static func chipAttributed(_ reaction: PostItem.Reaction) -> NSAttributedString {
        NSAttributedString(string: reaction.label, attributes: [.font: chipFont, .foregroundColor: PostStyle.count])
    }
}
