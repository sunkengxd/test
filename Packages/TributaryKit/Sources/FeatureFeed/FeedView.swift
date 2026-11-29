import SwiftUI
import Observation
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
    @State private var pillReveal = ScrollLinkedReveal()
    @State private var scrollPhase: ScrollPhase = .idle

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
                // Its own view: the pill follows every scroll step, and only it should re-render.
                NewPostsPill(model: model, reveal: pillReveal)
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
        // Once the feed has posts, it stays in the collection view, also while a newly picked
        // source loads (its placeholders are the footer), so the source strip never jumps.
        if model.phase == .loaded || model.phase == .loading, !model.posts.isEmpty || model.filter != nil {
            FeedCollectionView(
                posts: model.posts,
                scope: model.filter,
                selectedPostID: selectedPostID,
                header: showsSourceStrip && model.sources.count > 1 ? AnyView(sourceStrip) : nil,
                footer: AnyView(footer.frame(maxWidth: .infinity)),
                headerKey: AnyHashable([AnyHashable(model.sources), AnyHashable(model.filter), AnyHashable(showsSourceStrip)]),
                footerKey: AnyHashable("\(model.phase)|\(model.isLoadingOlder)|\(model.hasOlder)|\(model.posts.isEmpty)"),
                scrollRequest: model.scrollRequest,
                cell: { AnyView(card(for: $0)) },
                onVisiblePostsChanged: { visible in
                    model.visiblePostsChanged(visible)
                    prefetchBelow(visible)
                },
                onRefresh: { await model.refresh() },
                pillReveal: pillReveal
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
        // The pill follows the reader's own scrolling, point for point.
        .onScrollPhaseChange { _, phase in
            scrollPhase = phase
            if phase == .idle { pillReveal.settle() }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            let top = -geometry.contentInsets.top
            let bottom = max(top, geometry.contentSize.height - geometry.containerSize.height + geometry.contentInsets.bottom)
            return min(max(geometry.contentOffset.y, top), bottom)
        } action: { old, new in
            if scrollPhase == .interacting || scrollPhase == .decelerating { pillReveal.scrolled(by: new - old) }
        }
        .onScrollTargetVisibilityChange(idType: Post.ID.self, threshold: 0.35) { visible in
            model.visiblePostsChanged(visible)
            prefetchBelow(visible)
        }
        .onChange(of: model.scrollRequest) { _, request in
            guard let request else { return }
            pillReveal.hide()
            var transaction = request.animated ? Transaction(animation: .gentle) : Transaction()
            transaction.disablesAnimations = !request.animated
            withTransaction(transaction) {
                switch request.target {
                case .top: scrollPosition.scrollTo(edge: .top)
                case .post(let id) where id == model.posts.first?.id: scrollPosition.scrollTo(edge: .top)
                case .post(let id): scrollPosition.scrollTo(id: id, anchor: .top)
                }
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
        if model.posts.isEmpty, model.phase == .loading {
            // A source picked from the strip, still loading.
            VStack(spacing: Metrics.feedSpacing) {
                PostPlaceholder()
                PostPlaceholder()
            }
            .transition(.opacity)
        } else if model.posts.isEmpty {
            ContentUnavailableView("No Posts Yet", systemImage: "tray",
                                   description: Text("New posts from this source will show up here."))
                .padding(.vertical, 40)
        } else if model.isLoadingOlder || model.hasOlder {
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
    /// Follows the tap right away (animated), ahead of the model's round trip.
    @State private var shown: Source.ID?

    init(sources: [Source], selection: Source.ID?, onSelect: @escaping (Source.ID?) -> Void) {
        self.sources = sources
        self.selection = selection
        self.onSelect = onSelect
        _shown = State(initialValue: selection)
    }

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
        .onChange(of: selection) { _, new in
            guard new != shown else { return }
            withAnimation(.snappyBounce) { shown = new }
        }
    }

    private func item(id: Source.ID?, title: String, unread: Bool = false, @ViewBuilder avatar: () -> some View) -> some View {
        let isSelected = shown == id
        return Button {
            withAnimation(.snappyBounce) { shown = id }
            onSelect(id)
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

// MARK: - New posts pill

    /// Offered while there are posts above the reader they haven't seen, and pulled into view by
    /// scrolling up: it follows the scroll point for point (down hides it the same way) and settles
    /// to fully in or out when the scroll comes to rest. Tapping it is the only way the feed
    /// scrolls up on its own.
private struct NewPostsPill: View {
    let model: FeedViewModel
    let reveal: ScrollLinkedReveal

    var body: some View {
        content.animation(.snappyBounce, value: model.unseenAbove.count)
    }

    @ViewBuilder private var content: some View {
        let unseen = model.unseenPosts
        let progress = reveal.progress
        if !unseen.isEmpty || model.hasNewer, progress > 0 {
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
            .scaleEffect(0.8 + 0.2 * progress, anchor: .top)
            .offset(y: -(1 - progress) * 36)
            .opacity(Double(min(progress * 1.5, 1)))
            .allowsHitTesting(progress > 0.5)
            .transition(.scale(scale: 0.8, anchor: .top).combined(with: .opacity))
            .sensoryFeedback(.impact(weight: .light), trigger: unseen.count) { old, new in new > old }
            .accessibilityHint("Scrolls to the newest posts")
        }
    }
}


/// How far the "new posts" pill is pulled into view (0...1). It moves with the scroll like
/// Safari's toolbar, not on a direction change: every point scrolled up reveals a point of it,
/// every point scrolled down hides one, and when the scroll comes to rest a half-shown pill
/// settles to whichever side is nearer.
@MainActor
@Observable
final class ScrollLinkedReveal {
    private(set) var progress: CGFloat = 0
    /// Points of scrolling between hidden and fully shown.
    private let distance: CGFloat = 72

    /// `delta` > 0: the content moved up (the reader scrolled down the feed).
    func scrolled(by delta: CGFloat) {
        guard delta != 0 else { return }
        let next = min(max(progress - delta / distance, 0), 1)
        if next != progress { progress = next }
    }

    func settle() {
        let target: CGFloat = progress >= 0.5 ? 1 : 0
        guard target != progress else { return }
        withAnimation(.snappy(duration: 0.25)) { progress = target }
    }

    func hide() {
        guard progress != 0 else { return }
        withAnimation(.snappy(duration: 0.25)) { progress = 0 }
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
