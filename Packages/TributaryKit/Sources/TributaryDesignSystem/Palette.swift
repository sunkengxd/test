import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Telegram-style peer colors. Seeds 0...6 match Telegram's built-in accent ids
/// (red, orange, violet, green, cyan, blue, pink); larger seeds wrap around.
public enum PeerPalette {
    private static let pairs: [(top: Color, bottom: Color, name: Color)] = [
        (Color(red: 1.00, green: 0.53, blue: 0.47), Color(red: 0.89, green: 0.33, blue: 0.33), Color(red: 0.86, green: 0.30, blue: 0.29)),
        (Color(red: 1.00, green: 0.78, blue: 0.42), Color(red: 0.96, green: 0.55, blue: 0.24), Color(red: 0.86, green: 0.48, blue: 0.12)),
        (Color(red: 0.78, green: 0.62, blue: 1.00), Color(red: 0.56, green: 0.41, blue: 0.91), Color(red: 0.55, green: 0.38, blue: 0.88)),
        (Color(red: 0.57, green: 0.87, blue: 0.47), Color(red: 0.31, green: 0.70, blue: 0.33), Color(red: 0.24, green: 0.62, blue: 0.26)),
        (Color(red: 0.42, green: 0.87, blue: 0.90), Color(red: 0.20, green: 0.66, blue: 0.78), Color(red: 0.14, green: 0.60, blue: 0.70)),
        (Color(red: 0.45, green: 0.74, blue: 1.00), Color(red: 0.25, green: 0.52, blue: 0.93), Color(red: 0.20, green: 0.48, blue: 0.86)),
        (Color(red: 1.00, green: 0.56, blue: 0.75), Color(red: 0.89, green: 0.35, blue: 0.58), Color(red: 0.84, green: 0.30, blue: 0.53)),
    ]

    private static func pair(_ seed: Int) -> (top: Color, bottom: Color, name: Color) {
        pairs[((seed % pairs.count) + pairs.count) % pairs.count]
    }

    public static func gradient(for seed: Int) -> LinearGradient {
        let pair = pair(seed)
        return LinearGradient(colors: [pair.top, pair.bottom], startPoint: .top, endPoint: .bottom)
    }

    /// Color for a peer's name, tuned to stay legible on the card background.
    public static func nameColor(for seed: Int) -> Color {
        pair(seed).name
    }
}

public extension Color {
    /// Card surface that sits on the grouped background.
    static var cardBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }

    static var feedBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemGroupedBackground)
        #endif
    }

    static var incomingBubble: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }
}
