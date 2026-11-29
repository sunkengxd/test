import Observation
import SwiftUI

/// How much of a hosted cell is on screen, for SwiftUI content living inside a UIKit collection
/// view, where SwiftUI's own scroll-visibility modifiers don't see the scrolling.
@MainActor
@Observable
public final class CellVisibility {
    /// 0...1 of the cell's height inside the visible area.
    public var fraction: Double = 0
    public init() {}
}

public extension EnvironmentValues {
    /// Set by UIKit-hosted feeds; nil when the content sits in a SwiftUI scroll view.
    @Entry var cellVisibility: CellVisibility? = nil
}

private struct VisibilityChange: ViewModifier {
    let threshold: Double
    let action: (Bool) -> Void
    @Environment(\.cellVisibility) private var cellVisibility

    func body(content: Content) -> some View {
        if let cellVisibility {
            content
                .onChange(of: cellVisibility.fraction >= threshold, initial: true) { _, visible in action(visible) }
        } else {
            content.onScrollVisibilityChange(threshold: threshold, action)
        }
    }
}

public extension View {
    /// `onScrollVisibilityChange` that also works inside UIKit-hosted feed cells.
    func onFeedVisibilityChange(threshold: Double, _ action: @escaping (Bool) -> Void) -> some View {
        modifier(VisibilityChange(threshold: threshold, action: action))
    }
}
