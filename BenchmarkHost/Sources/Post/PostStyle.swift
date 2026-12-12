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
            s.addAttribute(.foregroundColor, value: link, range: NSRange(location: span.location, length: span.length))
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
