import Foundation

/// 엄격한 SemVer(major.minor.patch) 버전. prerelease/잘못된 형식은 거부한다.
struct AppSemVer: Equatable, Comparable, Hashable, Codable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    var description: String { "\(major).\(minor).\(patch)" }
    var tag: String { "v\(description)" }

    /// "1.3.0" 또는 "v1.3.0" 형식만 허용한다.
    static func parse(_ raw: String) -> AppSemVer? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let body: Substring
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            body = trimmed.dropFirst()
        } else {
            body = trimmed[...]
        }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(3)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            // 선행 0 금지(예: 01), 단 단일 "0"은 허용
            if part.count > 1 && part.first == "0" { return nil }
            guard let value = Int(part), value >= 0 else { return nil }
            nums.append(value)
        }
        return AppSemVer(major: nums[0], minor: nums[1], patch: nums[2])
    }

    static func < (lhs: AppSemVer, rhs: AppSemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// 플랫폼별 릴리스 아티팩트 이름.
enum AppUpdatePlatform: String, Equatable {
    case macOS
    case windows

    var assetName: String {
        switch self {
        case .macOS: return "GH-Status.dmg"
        case .windows: return "GH-Status-windows.zip"
        }
    }
}

/// GitHub Releases API에서 파싱한 검증된 최신 릴리스 정보.
struct AppUpdateRelease: Equatable {
    let version: AppSemVer
    let tagName: String
    let releaseURL: URL
    let publishedAt: String?
    let notes: String
    let assetName: String
    let assetURL: URL
    let assetSize: Int64?
}

/// 업데이트 확인 결과 상태.
enum AppUpdateDecision: Equatable {
    case upToDate
    case available(AppUpdateRelease)
    case skipped(AppUpdateRelease)
}

/// 앱 업데이트 모델, 릴리스 파싱, 호스트 화이트리스트 검증 및 스킵 판정.
enum AppUpdate {
    static let repo = "Junjak-Personal/github-dashboard"
    static let latestAPIURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    static let latestReleasePageURL = URL(string: "https://github.com/\(repo)/releases/latest")!
    static let expectedTeamIdentifier = "7D92AXK55P"
    static let checkIntervalSeconds: TimeInterval = 6 * 3600

    private static let exactAllowedAssetHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    /// 다운로드 URL 보안 검증: HTTPS 전용, 기본 포트, userinfo/제어문자 금지, GitHub 호스트 화이트리스트만 허용.
    static func validAssetURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value != 0x7F }) else { return nil }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let rawHost = components.host?.lowercased(),
              isAllowedAssetHost(rawHost),
              let url = components.url else {
            return nil
        }
        return url
    }

    /// 릴리스 웹 페이지 URL 검증: github.com의 이 저장소 releases 경로만 허용.
    static func validReleaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value != 0x7F }) else { return nil }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              components.host?.lowercased() == "github.com",
              components.path.lowercased().hasPrefix("/\(repo.lowercased())/releases/"),
              let url = components.url else {
            return nil
        }
        return url
    }

    static func isAllowedAssetHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        guard !lower.isEmpty, !lower.hasPrefix("."), !lower.hasSuffix("."), !lower.contains("..") else {
            return false
        }
        if exactAllowedAssetHosts.contains(lower) {
            return true
        }
        let suffix = ".githubusercontent.com"
        guard lower.hasSuffix(suffix) else { return false }
        let prefix = lower.dropLast(suffix.count)
        guard !prefix.isEmpty, !prefix.hasPrefix("-"), !prefix.hasSuffix("-") else { return false }
        return prefix.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 97 && scalar.value <= 122) // a-z
                || (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || scalar.value == 45 // -
                || scalar.value == 46 // .
        }
    }

    /// GitHub Releases API 응답(JSON)에서 현재 플랫폼의 안전하고 유효한 릴리스를 파싱한다.
    static func parseLatestRelease(
        from data: Data,
        platform: AppUpdatePlatform,
        includePrerelease: Bool = false
    ) -> AppUpdateRelease? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if (json["draft"] as? Bool) == true { return nil }
        if !includePrerelease && (json["prerelease"] as? Bool) == true { return nil }

        guard let tagName = json["tag_name"] as? String,
              let version = AppSemVer.parse(tagName) else {
            return nil
        }
        let rawHtmlURL = json["html_url"] as? String ?? ""
        let releaseURL = validReleaseURL(rawHtmlURL) ?? latestReleasePageURL
        let publishedAt = (json["published_at"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = summarizeNotes(json["body"] as? String ?? "")

        guard let assets = json["assets"] as? [[String: Any]] else { return nil }
        let wanted = platform.assetName
        guard let matched = assets.first(where: { ($0["name"] as? String) == wanted }),
              let rawDownload = matched["browser_download_url"] as? String,
              let assetURL = validAssetURL(rawDownload) else {
            return nil
        }
        let sizeNum = matched["size"] as? NSNumber
        let assetSize = sizeNum?.int64Value

        return AppUpdateRelease(
            version: version,
            tagName: tagName.trimmingCharacters(in: .whitespacesAndNewlines),
            releaseURL: releaseURL,
            publishedAt: (publishedAt?.isEmpty == false) ? publishedAt : nil,
            notes: notes,
            assetName: wanted,
            assetURL: assetURL,
            assetSize: assetSize
        )
    }

    /// 현재 버전과 최신 릴리스, 건너뛴 버전을 비교해 업데이트 여부를 판정한다.
    static func evaluate(
        currentVersion: String,
        latest: AppUpdateRelease,
        skippedVersion: String? = nil
    ) -> AppUpdateDecision {
        guard let current = AppSemVer.parse(currentVersion) else {
            return .upToDate
        }
        guard latest.version > current else {
            return .upToDate
        }
        if let skipped = skippedVersion,
           let skippedVer = AppSemVer.parse(skipped),
           skippedVer == latest.version {
            return .skipped(latest)
        }
        return .available(latest)
    }

    /// 배너를 표시할지 여부(새 버전이면서 사용자가 해당 버전을 닫지 않았을 때만 표시).
    static func shouldShowBanner(
        currentVersion: String,
        latest: AppUpdateRelease,
        skippedVersion: String?
    ) -> Bool {
        if case .available = evaluate(currentVersion: currentVersion, latest: latest, skippedVersion: skippedVersion) {
            return true
        }
        return false
    }

    /// 릴리스 노트 본문에서 짧은 한두 줄 요약을 뽑아낸다.
    static func summarizeNotes(_ raw: String, maxLength: Int = 220) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty
                    && !line.hasPrefix("<!--")
                    && !line.hasPrefix("**Full Changelog**")
                    && !line.hasPrefix("Full Changelog")
            }
            .map { line -> String in
                var cleaned = line
                while cleaned.hasPrefix("#") || cleaned.hasPrefix("-") || cleaned.hasPrefix("*") || cleaned.hasPrefix("•") {
                    cleaned.removeFirst()
                    cleaned = cleaned.trimmingCharacters(in: .whitespaces)
                }
                return cleaned
            }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "" }
        let joined = lines.prefix(3).joined(separator: " · ")
        if joined.count <= maxLength { return joined }
        let idx = joined.index(joined.startIndex, offsetBy: max(1, maxLength - 1))
        return String(joined[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
    }
}
