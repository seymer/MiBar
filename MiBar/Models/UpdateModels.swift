import Foundation

/// 语义化版本号（仅比较数字段，支持 "v" 前缀；预发布后缀不参与比较）。
nonisolated struct AppVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    let components: [Int]

    init?(components: [Int]) {
        guard !components.isEmpty, components.allSatisfy({ $0 >= 0 }) else { return nil }
        self.components = components
    }

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped: String
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            stripped = String(trimmed.dropFirst())
        } else {
            stripped = trimmed
        }
        let core = stripped.prefix { $0 != "-" && $0 != "+" }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            return nil
        }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        self.components = numbers
    }

    var description: String {
        components.map(String.init).joined(separator: ".")
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return false }
        }
        return true
    }
}

/// GitHub Releases API 的发布信息（仅保留更新检查需要的字段）。
nonisolated struct GitHubRelease: Codable, Equatable, Sendable {
    let tagName: String
    let name: String?
    let htmlURL: URL
    let body: String?
    let publishedAt: String?
    let prerelease: Bool?
    let draft: Bool?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
        case publishedAt = "published_at"
        case prerelease
        case draft
    }
}

/// 更新检查结果。
nonisolated enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(current: AppVersion, latest: AppVersion)
    case updateAvailable(current: AppVersion, latest: AppVersion, releaseURL: URL, notes: String?)
    case invalidVersion(String)
    case failed(String)
}

/// 更新检查纯逻辑：版本号比较、发布信息解析与结果判定。
nonisolated enum UpdateChecker {
    /// 与 README / 关于弹窗保持一致的发布仓库。
    static let repository = "extrastu/MiBar"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(repository)/releases")!

    static func parseRelease(data: Data) throws -> GitHubRelease {
        try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    /// 根据当前版本与最新发布判断是否需要更新。
    static func evaluate(currentVersion: String, release: GitHubRelease) -> UpdateCheckResult {
        guard let current = AppVersion(currentVersion) else {
            return .invalidVersion(currentVersion)
        }
        guard let latest = AppVersion(release.tagName) else {
            return .invalidVersion(release.tagName)
        }
        if latest > current {
            return .updateAvailable(
                current: current,
                latest: latest,
                releaseURL: release.htmlURL,
                notes: release.body?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return .upToDate(current: current, latest: latest)
    }
}
