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
- **Calm launch.** The feed is stored on disk. A relaunch shows last session's feed instantly, already at the post
  you were reading, with its images decoded, while TDLib starts in the background. If you were signed in, the
  sign-in screen never flashes.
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
- **Animated stickers & custom emoji.** Lottie (.tgs) and video (WebM/VP9) stickers, and animated custom emoji
  inline in text, in reactions and in the composer. One engine decodes each animation once per size into a shared
  frame cache, and a single display link drives everything visible (see "Animation engine" below).
- **Rich posts.** Formatting (bold, italic, code, links, mentions, spoilers you tap to reveal), albums in a
  justified mosaic, GIFs, files, link previews.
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

Tests (timeline merger, WebM demuxer, gzip): run `cd Packages/TributaryKit && swift test` on a Mac.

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
                              TimelineMerger, SQLite feed store, peer cache, selection persistence
  TributaryDesignSystem       Palette (Telegram peer colors), metrics, motion, formatting, button styles
  TributaryAnimation          Animated stickers/emoji: rlottie + libvpx decoders, WebM demuxer, shared frame
                              cache, one display-link clock, layer-backed views
  TributaryUI                 Shared components: PostCard, MediaMosaic, ReactionBar/Picker, CommentBubble,
                              MediaViewer, RemoteImage (media loading is injected via the environment)
  FeatureAuth / FeatureSources / FeatureFeed / FeatureComments
                              One view model + views per feature; depend on repository protocols only
```

The app drops to platform views where SwiftUI falls short:

- Looping GIFs use an `AVPlayerLayer` hosted in a `UIViewRepresentable` / `NSViewRepresentable`.
- Inline videos use `AVPlayerViewController` (iOS) or `AVPlayerView` (macOS), because SwiftUI's `VideoPlayer`
  can't hide its controls on demand and has no full-screen or Picture in Picture button.
- The iOS feed is a `UICollectionView` (SwiftUI cells via `UIHostingConfiguration`) with a custom layout. SwiftUI's
  lazy stacks keep the content offset when posts are inserted above, so the post you're reading would move; the
  layout instead shifts the offset by exactly the change above you, and rows above the screen that resize push
  the offset rather than the visible content.
- Text containing custom emoji, and the comment composer, use TextKit 2 (`UITextView` / `NSTextView`). Each emoji
  is an attachment view, so it can animate inline without re-rendering the text.

### Animation engine

- **Decoders.** Telegram's fork of rlottie (vendored C++ in `Vendor/rlottie`; upstream rlottie renders many of Telegram's animations incorrectly) renders Lottie; it's fast and thread-safe enough for
  dozens of small emoji. Video stickers are demuxed in Swift and decoded with libvpx
  (VP9, vendored in `Vendor/libvpx` and compiled as a regular package target) through a small C shim;
  the alpha channel is a second VP9 stream that's merged in with Accelerate.
- **Frame cache.** Each animation is decoded once per pixel size (sizes are bucketed) and shared by every view
  showing it, so repeated emoji stay in sync. Small animations keep every frame after the first loop; big stickers
  keep a short look-ahead window that's decoded in the background.
- **Clock.** One `CADisplayLink` drives all visible animations by swapping layer contents. Nothing runs when no
  animation is on screen, and power saving shows the first frame.

### Feed data flow

The feed is unidirectional, with SQLite (`FeedDatabase`, wrapped by `FeedStore`) as the source of truth.

- **Writers:** `FeedRepository` is the only writer. It records Telegram pages, live updates, and your own actions
  (reactions are applied optimistically and rolled back if Telegram refuses).
- **Readers:** `FeedViewModel` only observes committed snapshots and sends intents.
- **Launch:** the stored window is cut to start at the saved reading position, so the feed opens there without
  scrolling. Posts published while the app was closed are fetched and inserted above, out of sight, and counted on
  the "new posts" pill.
- **Files:** media stays in TDLib's on-disk file cache (Application Support, never purged by the OS). Posts store
  file paths relative to that directory, plus Telegram's remote file ids, so cached files survive app updates.
  Images below the screen are downloaded and decoded ahead of time.

## Behavior notes

- Reading a post in Tributary marks it as read in Telegram (`viewMessages` with `forceRead`) and counts as a view.
- Selected chats are kept "open" in TDLib while the feed is visible, so view counters and reactions stay live.
- Pinning the reading position relies on SwiftUI keeping the identified scroll target in place when content is
  inserted above it (`scrollPosition` + `scrollTargetLayout`). If that misbehaves on some OS version, the fallback
  is a `UICollectionView`/`NSCollectionView`-backed list that adjusts the content offset by hand.

## Known limitations

- libvpx is compiled from vendored source as portable C (no SIMD). That's fine for stickers because each frame is
  decoded once into the cache. `scripts/update-libvpx.sh <tag>` regenerates the vendored tree for a new release.
- Sending custom emoji requires Telegram Premium (Telegram's rule); the picker explains this to other users.
