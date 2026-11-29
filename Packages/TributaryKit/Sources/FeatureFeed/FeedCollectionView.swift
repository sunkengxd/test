#if os(iOS)
import SwiftUI
import TributaryDesignSystem
import TributaryModel
import TributaryUI
import UIKit

/// The feed's scroll view on iOS: a `UICollectionView` whose cells host the same SwiftUI views.
///
/// SwiftUI's lazy stacks can't keep the post you're reading in place when posts are inserted
/// above it: they keep the content offset, so everything visibly shifts down. UIKit gives exact
/// control: after an update, the offset is moved by exactly the change above the reader, and rows
/// above the screen that resize (new posts measuring themselves, images loading) push the offset
/// instead of the visible content.
struct FeedCollectionView: UIViewControllerRepresentable {
    let posts: [Post]
    /// Which timeline this is (the source filter). A change swaps the posts with an animation.
    let scope: Source.ID?
    let selectedPostID: Post.ID?
    let header: AnyView?
    let footer: AnyView
    /// Change whenever what the header/footer show changes; they're re-rendered only then.
    let headerKey: AnyHashable
    let footerKey: AnyHashable
    let scrollRequest: FeedViewModel.ScrollRequest?
    let cell: (Post) -> AnyView
    let onVisiblePostsChanged: ([Post.ID]) -> Void
    let onRefresh: () async -> Void
    let pillReveal: ScrollLinkedReveal

    @Environment(\.mediaLoader) private var mediaLoader
    @Environment(\.playbackPolicy) private var playbackPolicy
    @Environment(\.audioPlayback) private var audioPlayback

    func makeUIViewController(context: Context) -> FeedCollectionController {
        FeedCollectionController()
    }

    func updateUIViewController(_ controller: FeedCollectionController, context: Context) {
        controller.content = .init(
            header: header, footer: footer, cell: cell,
            onVisiblePostsChanged: onVisiblePostsChanged, onRefresh: onRefresh,
            mediaLoader: mediaLoader, playbackPolicy: playbackPolicy, audioPlayback: audioPlayback,
            pillReveal: pillReveal
        )
        controller.update(posts: posts, scope: scope, selectedPostID: selectedPostID,
                          headerKey: headerKey, footerKey: footerKey)
        if let scrollRequest, scrollRequest != controller.lastScrollRequest {
            controller.lastScrollRequest = scrollRequest
            controller.scroll(to: scrollRequest.target, animated: scrollRequest.animated)
        }
    }
}

enum FeedItem: Hashable {
    case header
    case post(Post.ID)
    case footer
}

final class FeedCollectionController: UIViewController, UICollectionViewDelegate {
    struct Content {
        var header: AnyView?
        var footer: AnyView
        var cell: (Post) -> AnyView
        var onVisiblePostsChanged: ([Post.ID]) -> Void
        var onRefresh: () async -> Void
        var mediaLoader: MediaLoader
        var playbackPolicy: PlaybackPolicy?
        var audioPlayback: AudioPlaybackController?
        var pillReveal: ScrollLinkedReveal
    }

    var content: Content?
    var lastScrollRequest: FeedViewModel.ScrollRequest?

    private let layout = AnchoredFeedLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var dataSource: UICollectionViewDiffableDataSource<Int, FeedItem>!
    private var posts: [Post.ID: Post] = [:]
    private var order: [Post.ID] = []
    private var selectedPostID: Post.ID?
    private var visibility: [Post.ID: CellVisibility] = [:]
    private var reportedVisible: [Post.ID] = []
    private var scope: Source.ID??
    private var headerKey: AnyHashable?
    private var footerKey: AnyHashable?
    /// For the pill: the last offset seen, and offset moves made by the layout rather than the reader.
    private var lastOffset: CGFloat?
    private var offsetAdjustment: CGFloat = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        // SwiftUI content that changes size on its own ("Show more", a reaction row wrapping)
        // re-measures its cell.
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            Task { @MainActor in
                await self?.content?.onRefresh()
                refresh?.endRefreshing()
            }
        }, for: .valueChanged)
        collectionView.refreshControl = refresh

        let registration = UICollectionView.CellRegistration<FeedCell, FeedItem> { [weak self] cell, _, item in
            guard let self else { return }
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration { self.rowView(for: item) }
                .margins(.all, 0)
                .minSize(height: 1)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: item)
        }
        layout.identifier = { [weak self] indexPath in self?.dataSource.itemIdentifier(for: indexPath) }
        layout.estimate = { [weak self] item, width in self?.estimatedHeight(for: item, width: width) ?? 300 }
        layout.onOffsetAdjustment = { [weak self] delta in self?.offsetAdjustment += delta }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Let the navigation bar's large title and scroll-edge effect follow this scroll view.
        var candidate: UIViewController? = self
        while let current = candidate, !(current.parent is UINavigationController) { candidate = current.parent }
        candidate?.setContentScrollView(collectionView, for: .top)
    }

    @ViewBuilder private func rowView(for item: FeedItem) -> some View {
        if let content {
            switch item {
            case .header:
                (content.header ?? AnyView(EmptyView()))
                    .environment(\.mediaLoader, content.mediaLoader)
            case .footer:
                content.footer
            case .post(let id):
                if let post = posts[id] {
                    content.cell(post)
                        .environment(\.mediaLoader, content.mediaLoader)
                        .environment(\.playbackPolicy, content.playbackPolicy)
                        .environment(\.audioPlayback, content.audioPlayback)
                        .environment(\.cellVisibility, visibility(for: id))
                        // A reused cell showing another post starts from fresh view state (images,
                        // reaction animations); reconfiguring the same post keeps it.
                        .id(id)
                }
            }
        }
    }

    private func visibility(for id: Post.ID) -> CellVisibility {
        if let existing = visibility[id] { return existing }
        let created = CellVisibility()
        visibility[id] = created
        return created
    }

    // MARK: Updates

    func update(posts newPosts: [Post], scope newScope: Source.ID?, selectedPostID newSelection: Post.ID?,
                headerKey newHeaderKey: AnyHashable, footerKey newFooterKey: AnyHashable) {
        guard isViewLoaded else {
            loadViewIfNeeded()
            return update(posts: newPosts, scope: newScope, selectedPostID: newSelection,
                          headerKey: newHeaderKey, footerKey: newFooterKey)
        }
        let headerChanged = newHeaderKey != headerKey
        let footerChanged = newFooterKey != footerKey
        // SwiftUI re-runs the representable for reasons unrelated to the list: skip the snapshot
        // rebuild (and the header/footer re-render) when nothing it shows changed.
        if !headerChanged, !footerChanged, newSelection == selectedPostID, scope == .some(newScope),
           newPosts.count == order.count, zip(newPosts, order).allSatisfy({ $0.id == $1 }),
           newPosts.allSatisfy({ posts[$0.id] == $0 }) {
            return
        }
        headerKey = newHeaderKey
        footerKey = newFooterKey
        // Another source: the posts are swapped with an animation, and the reader goes to the top
        // (the view model asks for it). Within a timeline, the reading position is kept instead.
        let switchesScope = scope != nil && scope != .some(newScope)
        scope = .some(newScope)
        let anchor = switchesScope ? nil : captureAnchor()

        var changed: [Post.ID] = newPosts.filter { posts[$0.id] != nil && posts[$0.id] != $0 }.map(\.id)
        if newSelection != selectedPostID {
            changed += [selectedPostID, newSelection].compactMap { $0 }
        }
        posts = Dictionary(newPosts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        order = newPosts.map(\.id)
        selectedPostID = newSelection
        visibility = visibility.filter { posts[$0.key] != nil }

        var snapshot = NSDiffableDataSourceSnapshot<Int, FeedItem>()
        snapshot.appendSections([0])
        var items: [FeedItem] = content?.header == nil ? [] : [.header]
        items += order.map(FeedItem.post)
        items.append(.footer)
        snapshot.appendItems(items)
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        let decorations: [FeedItem] = (headerChanged ? [.header] : []) + (footerChanged ? [.footer] : [])
        let reconfigure = (changed.map(FeedItem.post) + decorations).filter { existing.contains($0) && items.contains($0) }
        snapshot.reconfigureItems(Array(Set(reconfigure)))

        if switchesScope {
            layout.animatesTransitions = true
            dataSource.apply(snapshot, animatingDifferences: true) { [weak self] in
                self?.layout.animatesTransitions = false
            }
        } else {
            dataSource.apply(snapshot, animatingDifferences: false)
            restore(anchor)
        }
        reportVisibility()
    }

    /// The first post on screen and how far its top is from the visible top edge.
    private func captureAnchor() -> (id: Post.ID, offset: CGFloat)? {
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let candidates = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> (Post.ID, CGRect)? in
            guard case .post(let id) = dataSource.itemIdentifier(for: indexPath),
                  let frame = layout.layoutAttributesForItem(at: indexPath)?.frame, frame.maxY > top else { return nil }
            return (id, frame)
        }
        guard let first = candidates.min(by: { $0.1.minY < $1.1.minY }) else { return nil }
        return (first.0, first.1.minY - collectionView.contentOffset.y)
    }

    /// Puts the anchor post back exactly where it was on screen.
    private func restore(_ anchor: (id: Post.ID, offset: CGFloat)?) {
        guard let anchor, let indexPath = dataSource.indexPath(for: .post(anchor.id)) else { return }
        collectionView.layoutIfNeeded()
        guard let frame = layout.layoutAttributesForItem(at: indexPath)?.frame else { return }
        let target = frame.minY - anchor.offset
        if abs(target - collectionView.contentOffset.y) > 0.5 {
            offsetAdjustment += target - collectionView.contentOffset.y
            collectionView.contentOffset.y = target
        }
    }

    func scroll(to target: FeedViewModel.ScrollRequest.Target, animated: Bool) {
        let top = -collectionView.adjustedContentInset.top
        let offset: CGFloat
        switch target {
        case .top:
            offset = top
        case .post(let id):
            // The first post is the top of the list: show what's above it (the source strip) too.
            guard let indexPath = dataSource.indexPath(for: .post(id)) else { return }
            if id == order.first {
                offset = top
            } else {
                collectionView.layoutIfNeeded()
                guard let frame = layout.layoutAttributesForItem(at: indexPath)?.frame else { return }
                offset = max(frame.minY - Metrics.feedSpacing + top, top)
            }
        }
        content?.pillReveal.hide()
        collectionView.setContentOffset(CGPoint(x: 0, y: offset), animated: animated)
    }

    // MARK: Visibility

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        reportVisibility()
        trackPill(scrollView)
    }

    /// The pill follows the reader's own scrolling point for point; offset changes the reader
    /// didn't make (programmatic scrolls, rows resizing above the screen, rubber-banding) don't count.
    private func trackPill(_ scrollView: UIScrollView) {
        let insets = scrollView.adjustedContentInset
        let minY = -insets.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + insets.bottom)
        let y = min(max(scrollView.contentOffset.y, minY), maxY)
        defer {
            lastOffset = y
            offsetAdjustment = 0
        }
        guard let lastOffset, scrollView.isTracking || scrollView.isDecelerating else { return }
        content?.pillReveal.scrolled(by: y - lastOffset - offsetAdjustment)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { content?.pillReveal.settle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        content?.pillReveal.settle()
    }

    private func reportVisibility() {
        let insets = collectionView.adjustedContentInset
        let visibleRect = CGRect(x: 0, y: collectionView.contentOffset.y + insets.top,
                                 width: collectionView.bounds.width,
                                 height: collectionView.bounds.height - insets.top - insets.bottom)
        var visible: [(Post.ID, CGFloat)] = []
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard case .post(let id) = dataSource.itemIdentifier(for: indexPath),
                  let frame = layout.layoutAttributesForItem(at: indexPath)?.frame, frame.height > 0 else { continue }
            let fraction = visibleRect.intersection(frame).height / frame.height
            let tracker = visibility(for: id)
            if abs(tracker.fraction - fraction) > 0.01 { tracker.fraction = fraction }
            if fraction >= 0.35 { visible.append((id, frame.minY)) }
        }
        for (id, tracker) in visibility where !visible.contains(where: { $0.0 == id }) && tracker.fraction > 0 {
            if !collectionView.indexPathsForVisibleItems.contains(where: { dataSource.itemIdentifier(for: $0) == .post(id) }) {
                tracker.fraction = 0
            }
        }
        let ids = visible.sorted { $0.1 < $1.1 }.map(\.0)
        if ids != reportedVisible {
            reportedVisible = ids
            content?.onVisiblePostsChanged(ids)
        }
    }

    // MARK: Estimates

    /// A decent first guess keeps the correction small when a row measures itself.
    private func estimatedHeight(for item: FeedItem, width: CGFloat) -> CGFloat {
        switch item {
        case .header: return 96
        case .footer: return 80
        case .post(let id):
            guard let post = posts[id] else { return 300 }
            var height: CGFloat = 64 + 48 // header + reactions row
            if post.interactions.replies != nil { height += 46 }
            if !post.text.isEmpty {
                let charactersPerLine = max(width / 8.5, 20)
                let lines = min(ceil(CGFloat(post.text.string.count) / charactersPerLine) + CGFloat(post.text.string.filter { $0 == "\n" }.count), 12)
                height += lines * 22 + 10
            }
            if let first = post.media.first {
                height += min(width / CGFloat(first.size.aspectRatio), 520) + 10
            }
            height += CGFloat(post.attachments.count) * 76
            return height
        }
    }
}

/// Measures its hosted SwiftUI content at the width the layout gives it. UIKit only self-sizes cells
/// on its own for layouts it knows estimate sizes, so with a custom layout the cell does it here.
final class FeedCell: UICollectionViewCell {
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        let fitting = contentView.systemLayoutSizeFitting(
            CGSize(width: layoutAttributes.size.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        attributes.size.height = max(1, ceil(fitting.height))
        return attributes
    }
}

/// A vertical stack of rows whose heights are remembered per item, not per index, so inserts and
/// deletes don't scramble them. Rows that resize while they're above the visible top move the
/// content offset by the same amount, keeping what's on screen perfectly still.
final class AnchoredFeedLayout: UICollectionViewLayout {
    var identifier: ((IndexPath) -> FeedItem?)?
    var estimate: ((FeedItem, CGFloat) -> CGFloat)?
    /// Moves of the content offset made to keep the screen still (not the reader scrolling).
    var onOffsetAdjustment: ((CGFloat) -> Void)?
    /// While switching timelines: posts arriving slide up and fade in, departing ones fade out.
    var animatesTransitions = false

    private var heights: [FeedItem: CGFloat] = [:]
    private var frames: [CGRect] = []
    private var previousFrames: [CGRect] = []
    private var contentHeight: CGFloat = 0
    private var measuredWidth: CGFloat = 0

    private let spacing = Metrics.feedSpacing
    private let verticalInset: CGFloat = 12
    private let sideInset: CGFloat = 16

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        let boundsWidth = collectionView.bounds.width
        guard boundsWidth > sideInset * 2 else {
            frames = []
            contentHeight = 0
            return
        }
        let width = min(boundsWidth - sideInset * 2, Metrics.readableWidth)
        if abs(width - measuredWidth) > 0.5 {
            // Measured heights belong to the old width.
            heights.removeAll()
            measuredWidth = width
        }
        let x = (boundsWidth - width) / 2
        var y = verticalInset
        previousFrames = frames
        frames = []
        let count = collectionView.numberOfSections > 0 ? collectionView.numberOfItems(inSection: 0) : 0
        for index in 0..<count {
            let item = identifier?(IndexPath(item: index, section: 0))
            let height = item.flatMap { heights[$0] } ?? item.flatMap { estimate?($0, width) } ?? 300
            let frame = item == .header
                ? CGRect(x: 0, y: y, width: boundsWidth, height: height)
                : CGRect(x: x, y: y, width: width, height: height)
            frames.append(frame)
            y += height + spacing
        }
        contentHeight = count > 0 ? y - spacing + verticalInset : 0
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0, height: contentHeight)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        frames.indices.filter { frames[$0].intersects(rect) }.map { attributes(at: $0) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        frames.indices.contains(indexPath.item) ? attributes(at: indexPath.item) : nil
    }

    private func attributes(at index: Int) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
        attributes.frame = frames[index]
        return attributes
    }

    override func initialLayoutAttributesForAppearingItem(at itemIndexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard animatesTransitions, frames.indices.contains(itemIndexPath.item) else {
            return super.initialLayoutAttributesForAppearingItem(at: itemIndexPath)
        }
        let attributes = self.attributes(at: itemIndexPath.item)
        attributes.alpha = 0
        attributes.transform = CGAffineTransform(translationX: 0, y: 28).scaledBy(x: 0.97, y: 0.97)
        return attributes
    }

    override func finalLayoutAttributesForDisappearingItem(at itemIndexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard animatesTransitions, previousFrames.indices.contains(itemIndexPath.item) else {
            return super.finalLayoutAttributesForDisappearingItem(at: itemIndexPath)
        }
        let attributes = UICollectionViewLayoutAttributes(forCellWith: itemIndexPath)
        attributes.frame = previousFrames[itemIndexPath.item]
        attributes.alpha = 0
        attributes.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
        return attributes
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        abs(newBounds.width - (collectionView?.bounds.width ?? 0)) > 0.5
    }

    override func shouldInvalidateLayout(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                         withOriginalAttributes original: UICollectionViewLayoutAttributes) -> Bool {
        abs(preferred.frame.height - original.frame.height) > 0.5
    }

    override func invalidationContext(forPreferredLayoutAttributes preferred: UICollectionViewLayoutAttributes,
                                      withOriginalAttributes original: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        guard let collectionView, let item = identifier?(original.indexPath) else { return context }
        let delta = preferred.frame.height - original.frame.height
        heights[item] = preferred.frame.height
        // A row that starts above the visible top grows upwards: shift the offset with it.
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        if original.frame.minY < visibleTop - 0.5 {
            context.contentOffsetAdjustment = CGPoint(x: 0, y: delta)
            onOffsetAdjustment?(delta)
        }
        return context
    }
}
#endif
