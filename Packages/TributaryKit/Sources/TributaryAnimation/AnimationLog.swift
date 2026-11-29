import os

/// Diagnostics for the sticker/emoji/reaction animation pipeline. Filter Console (or Xcode's
/// console) by subsystem `app.tributary`, category `Animation`.
public enum AnimationLog {
    public static let logger = Logger(subsystem: "app.tributary", category: "Animation")
}
