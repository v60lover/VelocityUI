// Style.swift

import UIKit
import VelocityUI

/// Threads-like look: 36pt round avatars, 15pt text, gray metadata, outline action icons and a
/// hairline between posts. Light only for now (VelocityUI-hhtt adds themes).
enum Style {
    static let avatarSize: CGFloat = 36
    static let gutter: CGFloat = 10
    static let sideInset: CGFloat = 16
    /// Where the text column starts, measured from the cell's leading edge.
    static var columnInset: CGFloat { sideInset + avatarSize + gutter }
    static let mediaCorner: CGFloat = 8
    static let carouselHeight: CGFloat = 250

    static let text = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 1)
    static let secondary = VColorDescriptor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1)
    static let count = VColorDescriptor(red: 0.26, green: 0.26, blue: 0.26, alpha: 1)
    static let link = VColorDescriptor(red: 0, green: 0.584, blue: 0.965, alpha: 1)
    static let like = VColorDescriptor(red: 1, green: 0.188, blue: 0.251, alpha: 1)
    static let hairline = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 0.15)
    static let cardFill = VColorDescriptor(red: 0, green: 0, blue: 0, alpha: 0.04)

    static let body = VFontDescriptor(size: 15, weight: VFontDescriptor.regularWeight)
    static let name = VFontDescriptor(size: 15, weight: weight(.semibold))
    static let meta = VFontDescriptor(size: 13, weight: VFontDescriptor.regularWeight)
    static let cardTitle = VFontDescriptor(size: 14, weight: weight(.semibold))

    /// VFontDescriptor stores a `UIFont.Weight` as its `Double` bit pattern, and only regular and
    /// bold have public constants, so other weights are encoded here by hand (VelocityUI-oplf tracks
    /// a public API for this).
    static func weight(_ weight: UIFont.Weight) -> Int {
        Int(Int64(bitPattern: Double(weight.rawValue).bitPattern))
    }
}
