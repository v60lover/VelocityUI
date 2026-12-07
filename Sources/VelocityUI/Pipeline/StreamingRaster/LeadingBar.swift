// LeadingBar.swift

#if canImport(UIKit)
import UIKit

/// The blockquote bar `rasterizeText` fills before the text.
struct LeadingBar: Equatable {
    let color: VColorDescriptor
    let width: CGFloat

    init?(_ descriptor: TextDescriptor) {
        guard let color = descriptor.leadingBarColor, descriptor.leadingBarWidth > 0 else { return nil }
        self.color = color
        self.width = descriptor.leadingBarWidth
    }
}
#endif
