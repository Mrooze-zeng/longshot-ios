import Foundation

public enum AppConstants {
    public static let appGroupID = "group.com.example.longshot"
    public static let mainAppBundleID = "com.example.longshot"
    public static let broadcastExtensionBundleID = "com.example.longshot.broadcast"
    public static let controlExtensionBundleID = "com.example.longshot.control"

    public enum URLScheme {
        public static let scheme = "longshot"
        public static let startCapture = URL(string: "longshot://start-capture")!
        public static let stitchRecent = URL(string: "longshot://stitch-recent")!
        public static let stitchPending = URL(string: "longshot://stitch-pending")!
        public static let openHistory = URL(string: "longshot://history")!
    }

    public enum DarwinNotification {
        public static let captureStarted = "com.example.longshot.notify.captureStarted"
        public static let frameCaptured = "com.example.longshot.notify.frameCaptured"
        public static let captureFinished = "com.example.longshot.notify.captureFinished"
    }

    public enum DefaultsKey {
        public static let settings = "longshot.settings.v1"
        public static let pendingTrigger = "longshot.pendingTrigger.v1"
    }
}

public enum PendingLaunchTrigger: String, Codable, Sendable {
    case none
    case startBroadcast
    case stitchPendingSession
    case stitchRecentScreenshots
    case openHistory
}
