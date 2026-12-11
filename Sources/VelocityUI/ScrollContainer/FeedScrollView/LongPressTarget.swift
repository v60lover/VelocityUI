// LongPressTarget.swift

/// What a long press landed on. The frame passed alongside it belongs to this target.
public enum LongPressTarget: Hashable, Sendable {
    /// A node tagged with `.action(_:)`; the deepest tag under the finger wins.
    case action(ActionID)
    /// An untagged image, GIF or video. Its frame is the drawn media rect, a ready source for a
    /// lift or zoom preview, so media keeps double-tap-to-like without needing a tag.
    case media
    /// Anything else in the cell; the frame is the whole cell.
    case cell
}
