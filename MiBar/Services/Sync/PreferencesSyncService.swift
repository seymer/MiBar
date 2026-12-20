import Foundation
import os.log

/// 偏好同步的键值存储抽象，便于测试替换；生产环境使用 `NSUbiquitousKeyValueStore`。
protocol PreferencesSyncStorage: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: PreferencesSyncStorage {}

/// iCloud 键值存储封装：只读写白名单键的 JSON 记录，监听外部变更。
@MainActor
final class PreferencesSyncService {
    static let shared = PreferencesSyncService()

    private static let logger = Logger(subsystem: "com.lujinping.MiBar", category: "PreferencesSync")

    private let storage: PreferencesSyncStorage
    private let notificationCenter: NotificationCenter
    private var observer: NSObjectProtocol?

    /// 收到 iCloud 外部变更通知时回调（已切换到主线程）。
    var onExternalChange: (() -> Void)?

    init(
        storage: PreferencesSyncStorage = NSUbiquitousKeyValueStore.default,
        notificationCenter: NotificationCenter = .default
    ) {
        self.storage = storage
        self.notificationCenter = notificationCenter
        observer = notificationCenter.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.onExternalChange?()
            }
        }
    }

    func stop() {
        if let observer {
            notificationCenter.removeObserver(observer)
            self.observer = nil
        }
    }

    func loadRecord<Value: Codable & Equatable & Sendable>(
        _ type: Value.Type,
        for key: PreferencesSyncKey
    ) -> PreferencesSyncRecord<Value>? {
        guard let data = storage.data(forKey: key.rawValue) else { return nil }
        return try? JSONDecoder().decode(PreferencesSyncRecord<Value>.self, from: data)
    }

    func saveRecord<Value: Codable & Equatable & Sendable>(
        _ record: PreferencesSyncRecord<Value>,
        for key: PreferencesSyncKey
    ) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        storage.set(data, forKey: key.rawValue)
    }

    @discardableResult
    func synchronize() -> Bool {
        storage.synchronize()
    }
}
