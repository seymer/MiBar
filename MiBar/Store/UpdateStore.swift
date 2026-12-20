import Foundation
import Observation
import os.log

/// 更新检查状态（供关于弹窗展示）。
nonisolated enum UpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case finished(UpdateCheckResult)
}

/// 轻量更新检查 Store：手动触发请求 GitHub Releases 最新发布并与当前版本比较。
/// 不包含自动下载或静默安装；只访问公开的 GitHub API，不上传任何设备信息。
@MainActor
@Observable
final class UpdateStore {
    static let shared = UpdateStore()

    private static let logger = Logger(subsystem: "com.lujinping.MiBar", category: "UpdateStore")

    private(set) var state: UpdateCheckState = .idle
    private let session: URLSession
    private let currentVersionProvider: () -> String
    private let releaseURL: URL

    init(
        session: URLSession = .shared,
        releaseURL: URL = UpdateChecker.latestReleaseURL,
        currentVersionProvider: @escaping () -> String = {
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        }
    ) {
        self.session = session
        self.releaseURL = releaseURL
        self.currentVersionProvider = currentVersionProvider
    }

    /// 发起一次更新检查；检查中重复调用会被忽略。
    func checkForUpdates() async {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: releaseURL)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MiBar/\(currentVersionProvider())", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                state = .finished(.failed(String(localized: "网络响应异常")))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                state = .finished(.failed(String(localized: "服务器返回状态码 \(http.statusCode)")))
                return
            }
            let release = try UpdateChecker.parseRelease(data: data)
            state = .finished(UpdateChecker.evaluate(currentVersion: currentVersionProvider(), release: release))
        } catch {
            Self.logger.warning("⚠️ [UpdateStore] 检查更新失败: \(error.localizedDescription, privacy: .public)")
            state = .finished(.failed(String(localized: "无法连接更新服务器，请检查网络后重试")))
        }
    }

    func reset() {
        state = .idle
    }
}
