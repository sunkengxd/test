import SwiftUI
import TributaryModel
import TributaryUI

public extension FeedViewModel {
    /// Card actions backed by this feed, so a post behaves the same in the feed and above its comments.
    func actions(
        for post: Post,
        openURL: OpenURLAction,
        openMedia: @escaping (Int) -> Void,
        openComments: @escaping () -> Void
    ) -> PostActions {
        PostActions(
            toggleReaction: { [weak self] in self?.toggleReaction($0, on: post) },
            quickReact: { [weak self] in self?.quickReact(post) },
            loadAvailableReactions: { [weak self] in await self?.availableReactions(for: post) ?? [] },
            openComments: openComments,
            openMedia: openMedia,
            copyLink: { [weak self] in
                Task {
                    guard let url = await self?.link(for: post) else { return }
                    Clipboard.copy(url.absoluteString)
                }
            },
            openInTelegram: { [weak self] in
                Task {
                    guard let url = await self?.link(for: post) else { return }
                    openURL(url)
                }
            },
            showSource: { [weak self] in Task { await self?.setFilter(post.source.id) } },
            vote: { [weak self] options in self?.vote(options, on: post) }
        )
    }
}
