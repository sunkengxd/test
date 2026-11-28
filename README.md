# Tributary

All the Telegram channels and groups you pick, merged into **one chronological feed**, for iPhone, iPad and Mac.
You can read posts, react, and read or write comments without opening each channel separately.

## Features

- **One timeline, in true time order.** Posts from every selected source are merged by date, with pagination across
  all of them (see [`TimelineMerger`](Packages/TributaryKit/Sources/TributaryData/Timeline/TimelineMerger.swift)).
- **Live updates.** New posts appear at the top, or behind a "N new posts" pill if you've scrolled down. Edits,
  deletions, view counts and reactions update in place.
- **Reactions.** Tap a chip to toggle it, add one from the chat's allowed set, or double-tap a post for a quick ❤️.
  Changes show immediately and are rolled back if Telegram rejects them.
- **Comments.** Opens the channel's discussion thread with chat bubbles grouped by author. You can reply (swipe or use
  the context menu), react, and send. Pending sends are confirmed in place when Telegram acknowledges them.
- **Rich posts.** Formatting (bold, italic, code, links, mentions, spoilers you tap to reveal), albums in a justified
  mosaic, autoplaying silent GIFs, videos, files, audio, voice, polls, stickers and link previews.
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

The app drops to platform views in one place: silent looping GIFs use `AVPlayerLayer` hosted in a
`UIViewRepresentable` / `NSViewRepresentable`, because SwiftUI's `VideoPlayer` always shows playback controls.

## Behavior notes

- Reading a post in Tributary marks it as read in Telegram (`viewMessages` with `forceRead`) and counts as a view.
- Selected chats are kept "open" in TDLib while the feed is visible, so view counters and reactions stay live.
- Not implemented yet: voting in polls, playing voice/audio inline, sending media in comments, custom-emoji rendering
  (the fallback emoji is shown), and paid reactions.
