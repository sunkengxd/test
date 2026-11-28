import SwiftUI
import TributaryDesignSystem
import TributaryModel

public struct AvatarView: View {
    private let avatar: Avatar
    private let size: CGFloat

    public init(_ avatar: Avatar, size: CGFloat = 40) {
        self.avatar = avatar
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle().fill(PeerPalette.gradient(for: avatar.colorSeed))
            Text(avatar.initials)
                .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
            if avatar.photo != nil {
                RemoteImage(file: avatar.photo, preview: avatar.preview, priority: .avatar, maxPixelSize: size * 3)
                    .clipShape(.circle)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Overlapping avatars, e.g. recent commenters.
public struct AvatarStack: View {
    private let avatars: [Avatar]
    private let size: CGFloat

    public init(_ avatars: [Avatar], size: CGFloat = 22) {
        self.avatars = avatars
        self.size = size
    }

    public var body: some View {
        HStack(spacing: -size * 0.32) {
            ForEach(Array(avatars.prefix(3).enumerated()), id: \.offset) { index, avatar in
                AvatarView(avatar, size: size)
                    .padding(1.5)
                    .background(Color.cardBackground, in: .circle)
                    .zIndex(Double(3 - index))
            }
        }
    }
}
