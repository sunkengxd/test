import SwiftUI

public enum Metrics {
    public static let cardCornerRadius: CGFloat = 22
    public static let mediaCornerRadius: CGFloat = 14
    public static let bubbleCornerRadius: CGFloat = 18
    public static let cardPadding: CGFloat = 14
    public static let feedSpacing: CGFloat = 12
    /// Keeps the reading column comfortable on iPad and Mac.
    public static let readableWidth: CGFloat = 640
}

public extension Animation {
    /// The app's default interaction spring: quick, with a hint of bounce.
    static let snappyBounce = Animation.spring(response: 0.34, dampingFraction: 0.72)
    static let gentle = Animation.spring(response: 0.45, dampingFraction: 0.86)
}
