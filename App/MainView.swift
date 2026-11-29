import FeatureComments
import FeatureFeed
import FeatureSources
import SwiftUI
import TributaryData
import TributaryDesignSystem
import TributaryModel
import TributaryUI

/// Signed-in shell: a stack on iPhone, a three-column split on iPad and Mac.
struct MainView: View {
    let container: DataContainer
    let appModel: AppModel

    @State private var feed: FeedViewModel
    @State private var isPickingSources = false
    @State private var selectedPost: Post?
    @State private var path: [Post.ID] = []
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(container: DataContainer, appModel: AppModel) {
        self.container = container
        self.appModel = appModel
        _feed = State(initialValue: FeedViewModel(feed: container.feed, sources: container.sources,
                                                    reactions: container.reactions, polls: container.polls))
    }

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if isCompact { stack } else { split }
        }
        .task { await feed.run() }
        .onChange(of: isCompact) { _, compact in
            // Suspected: the open thread (and its draft) is rebuilt, and stack/split state drift apart.
            let pushed = path.count
            let selected = selectedPost != nil
            AuditLog.logger.notice("[layout-switch] now \(compact ? "stack" : "split", privacy: .public); stack path \(pushed), split selection \(selected ? "set" : "none", privacy: .public)")
        }
        .sheet(isPresented: $isPickingSources) {
            SourcesPickerView(model: SourcesViewModel(repository: container.sources))
        }
    }

    // MARK: iPhone

    private var stack: some View {
        NavigationStack(path: $path) {
            FeedView(model: feed, showsSourceStrip: true,
                     onOpenComments: { path.append($0.id); selectedPost = $0 },
                     onManageSources: { isPickingSources = true })
                .toolbar { toolbarContent }
                .navigationDestination(for: Post.ID.self) { id in
                    comments(for: id)
                }
        }
    }

    // MARK: iPad & Mac

    private var split: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(feed: feed, onManageSources: { isPickingSources = true })
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
        } content: {
            FeedView(model: feed, selectedPostID: selectedPost?.id, showsSourceStrip: false,
                     onOpenComments: { post in withAnimation(.gentle) { selectedPost = post } },
                     onManageSources: { isPickingSources = true })
                .navigationSplitViewColumnWidth(min: 420, ideal: 560)
                .toolbar { toolbarContent }
        } detail: {
            if let id = selectedPost?.id {
                NavigationStack { comments(for: id) }
            } else {
                ContentUnavailableView("No Post Selected", systemImage: "bubble.left.and.bubble.right",
                                       description: Text("Choose “Comments” on a post to join the discussion."))
            }
        }
    }

    @ViewBuilder private func comments(for id: Post.ID) -> some View {
        if let post = feed.post(withID: id) ?? (selectedPost?.id == id ? selectedPost : nil) {
            CommentsScreen(post: post, feed: feed, container: container)
                .id(id)
                .onAppear {
                    if selectedPost?.id != id {
                        AuditLog.logger.notice("[layout-switch] showing comments for a post other than the split selection")
                    }
                }
        } else {
            Color.clear.onAppear {
                AuditLog.logger.error("[layout-switch] pushed comments for a post that isn't in the current feed: blank screen")
            }
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("Sources", systemImage: "line.3.horizontal.decrease.circle") { isPickingSources = true }
                .help("Choose which channels and groups appear in the feed")
        }
        #if os(macOS)
        // On iPhone and iPad, pull to refresh is the standard; the Mac has no such gesture.
        ToolbarItem(placement: .primaryAction) {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await feed.refresh() } }
                .keyboardShortcut("r")
                .help("Refresh")
        }
        #endif
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            AccountMenu(appModel: appModel)
        }
        #endif
    }
}

/// Owns the per-thread view model so it survives post updates.
private struct CommentsScreen: View {
    let post: Post
    let feed: FeedViewModel
    @State private var model: CommentsViewModel
    @State private var viewer: MediaViewerRequest?
    @Environment(\.openURL) private var openURL

    init(post: Post, feed: FeedViewModel, container: DataContainer) {
        self.post = post
        self.feed = feed
        _model = State(initialValue: CommentsViewModel(postID: post.id, comments: container.comments,
                                                         reactions: container.reactions, polls: container.polls,
                                                         emoji: container.emoji))
    }

    var body: some View {
        CommentsView(
            model: model,
            post: post,
            postActions: feed.actions(
                for: post, openURL: openURL,
                openMedia: { viewer = MediaViewerRequest(media: post.media, index: $0) },
                openComments: {}
            )
        )
        .mediaViewer($viewer)
    }
}

private struct Sidebar: View {
    let feed: FeedViewModel
    let onManageSources: () -> Void

    private enum Item: Hashable {
        case all
        case source(Source.ID)
    }

    private var selection: Binding<Item?> {
        Binding(
            get: { feed.filter.map(Item.source) ?? .all },
            set: { item in
                if item == nil {
                    // Suspected: a deselect (click on empty space) is treated as picking All Posts.
                    AuditLog.logger.notice("[sidebar-deselect] sidebar selection cleared; switching to All Posts")
                }
                let id: Source.ID? = if case .source(let id) = item { id } else { nil }
                Task { await feed.setFilter(id) }
            }
        )
    }

    var body: some View {
        List(selection: selection) {
            Section {
                Label("All Posts", systemImage: "square.stack.3d.down.forward")
                    .tag(Item.all)
            }
            Section("Sources") {
                ForEach(feed.sources) { source in
                    HStack(spacing: 10) {
                        AvatarView(source.avatar, size: 26)
                        Text(source.title).lineLimit(1)
                    }
                    .badge(source.unreadCount)
                    .tag(Item.source(source.id))
                }
                Button("Manage Sources…", systemImage: "plus.circle", action: onManageSources)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .navigationTitle("Tributary")
    }
}
