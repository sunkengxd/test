import os

/// Diagnostics for suspected issues that need confirming on a device. Filter the console by
/// subsystem `app.tributary`, category `Audit`; each message starts with a `[tag]` naming the
/// suspected issue.
public enum AuditLog {
    public static let logger = Logger(subsystem: "app.tributary", category: "Audit")
}
