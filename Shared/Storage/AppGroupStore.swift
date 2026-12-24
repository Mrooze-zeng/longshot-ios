import Foundation

public final class AppGroupStore: @unchecked Sendable {
    public static let shared = AppGroupStore()

    private let lock = NSLock()
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()
    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    public let containerURL: URL
    public let defaults: UserDefaults
    public let sessionsDirectory: URL
    public let outputsDirectory: URL

    private var stateFileURL: URL {
        containerURL.appendingPathComponent("capture_state.json")
    }

    private var historyFileURL: URL {
        containerURL.appendingPathComponent("history.json")
    }

    private init() {
        let resolvedContainer: URL
        if let url = fileManager.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupID) {
            resolvedContainer = url
        } else {
            // 在未配置 App Group 的模拟器/单元测试环境下安全回退到 Documents 目录
            resolvedContainer = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LongShotFallback", isDirectory: true)
        }
        self.containerURL = resolvedContainer
        self.defaults = UserDefaults(suiteName: AppConstants.appGroupID) ?? .standard
        self.sessionsDirectory = resolvedContainer.appendingPathComponent("Sessions", isDirectory: true)
        self.outputsDirectory = resolvedContainer.appendingPathComponent("Outputs", isDirectory: true)

        ensureDirectory(containerURL)
        ensureDirectory(sessionsDirectory)
        ensureDirectory(outputsDirectory)
    }

    @discardableResult
    private func ensureDirectory(_ url: URL) -> URL {
        if !fileManager.fileExists(atPath: url.path) {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: - Settings

    public func loadSettings() -> StitchSettings {
        withLock {
            guard let data = defaults.data(forKey: AppConstants.DefaultsKey.settings),
                  let settings = try? decoder.decode(StitchSettings.self, from: data) else {
                return .default
            }
            return settings
        }
    }

    public func saveSettings(_ settings: StitchSettings) {
        withLock {
            guard let data = try? encoder.encode(settings) else { return }
            defaults.set(data, forKey: AppConstants.DefaultsKey.settings)
        }
    }

    // MARK: - Pending Trigger (used by Control Center / App Intents)

    public func setPendingTrigger(_ trigger: PendingLaunchTrigger) {
        defaults.set(trigger.rawValue, forKey: AppConstants.DefaultsKey.pendingTrigger)
    }

    public func consumePendingTrigger() -> PendingLaunchTrigger {
        guard let raw = defaults.string(forKey: AppConstants.DefaultsKey.pendingTrigger),
              let trigger = PendingLaunchTrigger(rawValue: raw) else {
            return .none
        }
        defaults.removeObject(forKey: AppConstants.DefaultsKey.pendingTrigger)
        return trigger
    }

    // MARK: - Capture Session State

    public func loadSessionState() -> CaptureSessionState {
        withLock {
            guard let data = try? Data(contentsOf: stateFileURL),
                  let state = try? decoder.decode(CaptureSessionState.self, from: data) else {
                return .idle
            }
            return state
        }
    }

    public func saveSessionState(_ state: CaptureSessionState) {
        withLock {
            var mutable = state
            mutable.updatedAt = Date()
            guard let data = try? encoder.encode(mutable) else { return }
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    public func framesDirectory(for sessionID: String) -> URL {
        ensureDirectory(
            sessionsDirectory
                .appendingPathComponent(sessionID, isDirectory: true)
                .appendingPathComponent("frames", isDirectory: true)
        )
    }

    public func frameURLs(for sessionID: String) -> [URL] {
        let dir = framesDirectory(for: sessionID)
        guard let items = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return items
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public func cleanupSession(_ sessionID: String) {
        let dir = sessionsDirectory.appendingPathComponent(sessionID, isDirectory: true)
        try? fileManager.removeItem(at: dir)
    }

    // MARK: - Output History

    public func outputURL(for fileName: String) -> URL {
        outputsDirectory.appendingPathComponent(fileName)
    }

    public func loadHistory() -> [LongShotRecord] {
        withLock {
            guard let data = try? Data(contentsOf: historyFileURL),
                  let items = try? decoder.decode([LongShotRecord].self, from: data) else {
                return []
            }
            return items.sorted { $0.createdAt > $1.createdAt }
        }
    }

    public func appendRecord(_ record: LongShotRecord) {
        withLock {
            var items = loadHistoryUnlocked()
            items.removeAll { $0.id == record.id }
            items.insert(record, at: 0)
            saveHistoryUnlocked(items)
        }
    }

    public func deleteRecord(_ record: LongShotRecord) {
        withLock {
            var items = loadHistoryUnlocked()
            items.removeAll { $0.id == record.id }
            saveHistoryUnlocked(items)
            try? fileManager.removeItem(at: outputURL(for: record.fileName))
        }
    }

    public func clearAllHistory() {
        withLock {
            let items = loadHistoryUnlocked()
            for item in items {
                try? fileManager.removeItem(at: outputURL(for: item.fileName))
            }
            saveHistoryUnlocked([])
        }
    }

    public func totalHistoryBytes() -> Int64 {
        loadHistory().reduce(0) { $0 + $1.fileSizeBytes }
    }

    private func loadHistoryUnlocked() -> [LongShotRecord] {
        guard let data = try? Data(contentsOf: historyFileURL),
              let items = try? decoder.decode([LongShotRecord].self, from: data) else {
            return []
        }
        return items.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveHistoryUnlocked(_ records: [LongShotRecord]) {
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: historyFileURL, options: .atomic)
    }

    public func latestOutputURL() -> URL? {
        guard let first = loadHistory().first else { return nil }
        let url = outputURL(for: first.fileName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }
}
