import SwiftUI
import TributaryDesignSystem
import TributaryModel
import TributaryUI

public struct FeedView: View {
    private let model: FeedViewModel
    private let selectedPostID: Post.ID?
    private let showsSourceStrip: Bool
    private let onOpenComments: (Post) -> Void
    private let onManageSources: () -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.mediaLoader) private var mediaLoader
    @Namespace private var mediaNamespace
    @State private var viewer: MediaViewerRequest?
    @State private var scrollPosition: ScrollPosition

    public init(
        model: FeedViewModel, selectedPostID: Post.ID? = nil, showsSourceStrip: Bool,
        onOpenComments: @escaping (Post) -> Void, onManageSources: @escaping () -> Void
    ) {
        self.model = model
        self.selectedPostID = selectedPostID
        self.showsSourceStrip = showsSourceStrip
        self.onOpenComments = onOpenComments
        self.onManageSources = onManageSources
        // Start out tracking the restored post, not the top edge. Tracked by identity, the post
        // stays where it is when newer posts are inserted above it; tracking the edge, the scroll
        // view would stay at the top and show the new posts instead.
        _scrollPosition = State(initialValue: model.posts.first.map { ScrollPosition(id: $0.id, anchor: .top) }
            ?? ScrollPosition(idType: Post.ID.self))
    }

    public var body: some View {
        content
            .background(Color.feedBackground)
            .navigationTitle(model.filterSource?.title ?? String(localized: "Feed"))
            // Animations are scoped to the overlays. An implicit animation on the whole feed would
            // also animate posts being inserted above the reader, fighting the scroll view's
            // position correction (and UIKit logs "Decomposition of 'bounds'…").
            .overlay(alignment: .top) {
                newPostsPill.animation(.snappyBounce, value: model.unseenAbove.count)
            }
            .overlay(alignment: .bottom) {
                banner.animation(.gentle, value: model.banner)
            }
            .mediaViewer($viewer, zoomNamespace: mediaNamespace)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .noSources:
            ContentUnavailableView {
                Label("Build Your Feed", systemImage: "square.stack.3d.down.forward")
            } description: {
                Text("Pick the channels and groups you follow. Their posts will appear here in one timeline.")
            } actions: {
                Button("Choose Sources", action: onManageSources)
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        case .failed(let error) where model.posts.isEmpty:
            ContentUnavailableView {
                Label("Couldn't Load Feed", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error.message)
            } actions: {
                Button("Try Again") { Task { await model.refresh() } }
                    .buttonStyle(.glassProminent)
            }
        default:
            timeline
        }
    }

    @ViewBuilder private var timeline: some View {
        #if os(iOS)
        if model.phase == .loaded, !model.posts.isEmpty {
            FeedCollectionView(
                posts: model.posts,
                selectedPostID: selectedPostID,
                header: showsSourceStrip && model.sources.count > 1 ? AnyView(sourceStrip) : nil,
                footer: AnyView(footer.frame(maxWidth: .infinity)),
                scrollRequest: model.scrollRequest,
                cell: { AnyView(card(for: $0)) },
                onVisiblePostsChanged: { visible in
                    model.visiblePostsChanged(visible)
                    prefetchBelow(visible)
                },
                onRefresh: { await model.refresh() }
            )
            .ignoresSafeArea(edges: .vertical)
        } else {
            swiftUITimeline
        }
        #else
        swiftUITimeline
        #endif
    }

    private var sourceStrip: some View {
        SourceStrip(sources: model.sources, selection: model.filter) { id in
            Task { await model.setFilter(id) }
        }
        .padding(.top, 4)
    }

    /// SwiftUI's own scroll view: the Mac feed, and loading/empty states everywhere.
    private var swiftUITimeline: some View {
        ScrollView {
            // The strip is ordinary scroll content, so it moves with the large title, collapses
            // with it and follows the refresh control. It sits outside the scroll-target layout:
            // only posts are scroll targets, so the post the reader is on stays pinned even when
            // they're at the very top and new posts arrive.
            if showsSourceStrip, model.sources.count > 1 {
                SourceStrip(sources: model.sources, selection: model.filter) { id in
                    Task { await model.setFilter(id) }
                }
                .padding(.top, 4)
            }

            LazyVStack(spacing: Metrics.feedSpacing) {
                if model.phase == .loading {
                    ForEach(0..<3, id: \.self) { _ in PostPlaceholder() }
                } else if model.posts.isEmpty {
                    ContentUnavailableView("No Posts Yet", systemImage: "tray",
                                           description: Text("New posts from your sources will show up here."))
                        .padding(.top, 60)
                } else {
                    // No spinner above the posts while newer ones load: anything inserted above
                    // the reader would move them. Newer posts arrive out of sight by design.
                    ForEach(model.posts) { post in
                        card(for: post)
                            .id(post.id)
                    }
                    footer
                }
            }
            // Posts are scroll targets, so the scroll position is tracked by post identity. When posts
            // are inserted above, the post under the reader's eyes stays exactly where it is.
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: Metrics.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($scrollPosition, anchor: .top)
        .onScrollTargetVisibilityChange(idType: Post.ID.self, threshold: 0.35) { visible in
            model.visiblePostsChanged(visible)
            prefetchBelow(visible)
        }
        .onChange(of: model.scrollRequest) { _, request in
            guard let request else { return }
            if request.animated {
                withAnimation(.gentle) { scrollPosition.scrollTo(id: request.postID, anchor: .top) }
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { scrollPosition.scrollTo(id: request.postID, anchor: .top) }
            }
        }
        .refreshable { await model.refresh() }
    }

    /// Readies the images of the next few posts below the screen.
    private func prefetchBelow(_ visible: [Post.ID]) {
        let lowest = visible.compactMap { id in model.posts.firstIndex { $0.id == id } }.max() ?? -1
        let upcoming = model.posts.dropFirst(lowest + 1).prefix(6)
        MediaPrefetcher.prefetch(Array(upcoming), loader: mediaLoader)
    }

    private func card(for post: Post) -> some View {
        PostCard(
            post: post,
            isSelected: post.id == selectedPostID,
            mediaNamespace: mediaNamespace,
            actions: model.actions(
                for: post,
                openURL: openURL,
                openMedia: { viewer = MediaViewerRequest(media: post.media, index: $0) },
                openComments: { onOpenComments(post) }
            )
        )
    }

    @ViewBuilder private var footer: some View {
        if model.isLoadingOlder || model.hasOlder {
            ProgressView()
                .padding(.vertical, 24)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.title2)
                Text("That's everything")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, 32)
        }
    }

    /// Shown while there are posts above the reader they haven't seen. Tapping it is the only way
    /// the feed scrolls up on its own.
    @ViewBuilder private var newPostsPill: some View {
        let unseen = model.unseenPosts
        if !unseen.isEmpty || model.hasNewer {
            Button {
                Task { await model.jumpToLatest() }
            } label: {
                HStack(spacing: 8) {
                    if !unseen.isEmpty {
                        AvatarStack(Array(unseen.map(\.source.avatar).uniqued().prefix(3)), size: 20)
                    }
                    Group {
                        if unseen.isEmpty {
                            Text("Jump to latest")
                        } else {
                            Text("^[\(unseen.count) new post](inflect: true)\(model.hasNewer ? "+" : "")")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.numericText(value: Double(unseen.count)))
                    Image(systemName: "arrow.up")
                        .font(.footnote.weight(.bold))
                }
                .padding(.leading, unseen.isEmpty ? 14 : 8).padding(.trailing, 14)
                .frame(height: 40)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .scale(scale: 0.8)).combined(with: .opacity))
            .sensoryFeedback(.impact(weight: .light), trigger: unseen.count) { old, new in new > old }
            .accessibilityHint("Scrolls to the newest posts")
        }
    }

    @ViewBuilder private var banner: some View {
        if let banner = model.banner {
            Label(banner.message, systemImage: "exclamationmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16).frame(minHeight: 44)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: banner) {
                    try? await Task.sleep(for: .seconds(3))
                    model.banner = nil
                }
                .onTapGesture { model.banner = nil }
        }
    }
}

// MARK: - Source strip

/// Story-style row of sources at the top of the compact feed; tapping filters the timeline.
private struct SourceStrip: View {
    let sources: [Source]
    let selection: Source.ID?
    let onSelect: (Source.ID?) -> Void
    @Namespace private var ring

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                item(id: nil, title: String(localized: "All")) {
                    Circle().fill(Color.accentColor.gradient)
                        .overlay(Image(systemName: "square.stack.3d.down.forward.fill").font(.title3).foregroundStyle(.white))
                }
                ForEach(sources) { source in
                    item(id: source.id, title: source.title, unread: source.unreadCount > 0) {
                        AvatarView(source.avatar, size: 52)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func item(id: Source.ID?, title: String, unread: Bool = false, @ViewBuilder avatar: () -> some View) -> some View {
        let isSelected = selection == id
        return Button {
            withAnimation(.snappyBounce) { onSelect(id) }
        } label: {
            VStack(spacing: 6) {
                avatar()
                    .frame(width: 52, height: 52)
                    .padding(4)
                    .overlay {
                        if isSelected {
                            Circle().strokeBorder(Color.accentColor, lineWidth: 2.5)
                                .matchedGeometryEffect(id: "ring", in: ring)
                        } else if unread {
                            Circle().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1.5)
                        }
                    }
                Text(title)
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .frame(width: 66)
            }
        }
        .buttonStyle(.pressable)
        .sensoryFeedback(.selection, trigger: isSelected)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Placeholder

private struct PostPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().frame(width: 140, height: 10)
                    Capsule().frame(width: 70, height: 8)
                }
            }
            Capsule().frame(height: 10)
            Capsule().frame(width: 220, height: 10)
            RoundedRectangle(cornerRadius: Metrics.mediaCornerRadius).frame(height: 180)
        }
        .foregroundStyle(.quaternary)
        .padding(Metrics.cardPadding)
        .shimmering()
        .cardSurface()
        .accessibilityHidden(true)
    }
}

extension Sequence where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
