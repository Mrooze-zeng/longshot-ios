import Foundation
import CoreFoundation

public final class DarwinNotifier: @unchecked Sendable {
    public static let shared = DarwinNotifier()

    private init() {}

    public func post(_ name: String) {
        let cfName = CFNotificationName(name as CFString)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            cfName,
            nil,
            nil,
            true
        )
    }

    public func addObserver(
        name: String,
        observer: UnsafeRawPointer,
        callback: @escaping CFNotificationCallback
    ) {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observer,
            callback,
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    public func removeObserver(observer: UnsafeRawPointer, name: String? = nil) {
        if let name {
            CFNotificationCenterRemoveObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                observer,
                CFNotificationName(name as CFString),
                nil
            )
        } else {
            CFNotificationCenterRemoveEveryObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                observer
            )
        }
    }
}
