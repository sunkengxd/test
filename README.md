# Tributary

All the Telegram channels and groups you pick, merged into **one chronological feed**, for iPhone, iPad and Mac.
You can read posts, react, and read or write comments without opening each channel separately.

## Features

- **One timeline, in true time order.** Posts from every selected source are merged by date, with pagination across
  all of them (see [`TimelineMerger`](Packages/TributaryKit/Sources/TributaryData/Timeline/TimelineMerger.swift)).
- **Your place is kept.** The feed never scrolls by itself. New posts are inserted *above* the post you're
  reading while it stays pinned on screen, and a "N new posts" pill offers to take you up. Your position is
  saved as you scroll and restored after relaunching or being suspended. Posts in the gap between your saved
  position and now are filled in above you, oldest-to-newest across all sources.
- **Live updates.** Edits, deletions, view counts, reactions and poll results update in place.
- **Inline video.** Videos stream straight from Telegram (byte ranges are fetched on demand through an
  `AVAssetResourceLoader`), preview muted while on screen, and play with sound in place when tapped. Full screen
  and Picture in Picture come from the system player.
- **Autoplay & power saving.** Separate autoplay switches for videos, GIFs and animated stickers/emoji. Like
  Telegram's power saving, everything stays still while you're unplugged and below a battery threshold you choose
  (optionally also in Low Power Mode). Tapping still plays.
- **Reactions.** Tap a chip to toggle it, add one from the chat's allowed set (custom emoji included), or
  double-tap a post for a quick ❤️. Paid ⭐️ reactions ask for confirmation first. Changes show immediately and
  are rolled back if Telegram rejects them.
- **Comments.** Opens the channel's discussion thread with chat bubbles grouped by author. You can reply (swipe or
  use the context menu), react, and send text, photos, videos and files (sent as an album when there are several).
- **Polls & quizzes.** Vote (single or multiple choice), see results animate in, retract where allowed; quizzes
  show the right answer and the explanation.
- **Voice & audio.** Voice messages play inline with a seekable waveform. Telegram's Ogg/Opus is demuxed in-app
  and decoded with Apple's Opus codec. Music files play inline too.
- **Rich posts.** Formatting (bold, italic, code, links, mentions, spoilers you tap to reveal), custom emoji
  inline, albums in a justified mosaic, GIFs, animated (Lottie) stickers, files, link previews.
- **Sign-in.** Phone number with code and 2FA password, or QR-code login from another device.
- **Source picker.** Search, filter by Channels / Groups / Selected, or pick a whole Telegram folder at once.
- **Adaptive layout.** On iPhone: a stack with a story-style source strip for filtering. On iPad and Mac: a
  three-column split (sources sidebar → feed → comments), keyboard shortcuts (⌘R refresh, ⌘↩ send, arrow keys in the
  media viewer), and a Settings window on macOS.
- **Liquid Glass** is used only for floating controls (composer, pills, viewer chrome), as the HIG recommends. Content
  stays on solid surfaces.

## Getting started

Requirements: Xcode 26, iOS 26 / macOS 26 SDKs, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

1. Create an app at [my.telegram.org/apps](https://my.telegram.org/apps) to get an API ID and hash.
2. Run `cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig` and fill in both values. This file is git-ignored.
3. Run `xcodegen generate`, then open `Tributary.xcodeproj`.
4. Choose your signing team, pick the iOS or macOS destination, and run.

The first package resolve downloads TDLibFramework (about 300 MB).

Tests for the timeline merger: run `cd Packages/TributaryKit && swift test` on a Mac.

## Architecture

The structure follows Now in Android principles, written as conventional Swift: layers split by concern, TDLib DTOs
never used as the domain model, reactive streams, and unidirectional data flow (an `@Observable` view model owns state,
and views send it intents).

```
App/                          Composition root: AppModel (TDLib lifecycle, auth gate), adaptive MainView
Packages/TributaryKit/
  TributaryModel              Domain types (Source, Post, Comment, Reaction, StyledText…), no dependencies
  TributaryTelegram           Owns the TDLib client and fans its update stream out
  TributaryData               Repositories (protocols + TDLib implementations), DTO → domain mappers,
                              TimelineMerger, peer cache, selection persistence
  TributaryDesignSystem       Palette (Telegram peer colors), metrics, motion, formatting, button styles
  TributaryUI                 Shared components: PostCard, MediaMosaic, ReactionBar/Picker, CommentBubble,
                              MediaViewer, RemoteImage (media loading is injected via the environment)
  FeatureAuth / FeatureSources / FeatureFeed / FeatureComments
                              One view model + views per feature; depend on repository protocols only
```

The app drops to platform views where SwiftUI falls short:

- Looping GIFs use an `AVPlayerLayer` hosted in a `UIViewRepresentable` / `NSViewRepresentable`.
- Inline videos use `AVPlayerViewController` (iOS) or `AVPlayerView` (macOS), because SwiftUI's `VideoPlayer`
  can't hide its controls on demand and has no full-screen or Picture in Picture button.

## Behavior notes

- Reading a post in Tributary marks it as read in Telegram (`viewMessages` with `forceRead`) and counts as a view.
- Selected chats are kept "open" in TDLib while the feed is visible, so view counters and reactions stay live.
- Pinning the reading position relies on SwiftUI keeping the identified scroll target in place when content is
  inserted above it (`scrollPosition` + `scrollTargetLayout`). If that misbehaves on some OS version, the fallback
  is a `UICollectionView`/`NSCollectionView`-backed list that adjusts the content offset by hand.

## Known limitations

- WebM (video) stickers show their still image; AVFoundation can't decode VP9/WebM.
- Custom emoji inside text are shown as still images (SwiftUI `Text` can't host animation); in reactions they animate.
