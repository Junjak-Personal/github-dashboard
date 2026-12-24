import Foundation
import Security

/// 토큰은 이 기기의 키체인에만 두고 다른 기기로 넘기지 않는다.
enum Token {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.junjak.ghstatus.token",
        kSecAttrAccount as String: "github",
    ]

    static func read() -> String? {
        var query = base
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) throws {
        clear()
        var item = base
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(text: "토큰을 키체인에 저장하지 못했습니다. 코드 \(status)") }
    }

    static func clear() {
        SecItemDelete(base as CFDictionary)
        _ = SnapshotCache.clear()
        UserDefaults.standard.removeObject(forKey: "names")
        UserDefaults.standard.removeObject(forKey: "namesAt")
        _ = WidgetStatus.clear()
    }
}

/// 아이폰에는 gh가 없어서 api.github.com에 직접 보낸다.
enum Transport {
    static let wrongOrg = "조직 이름과 토큰의 대상 조직을 확인해 주세요. 조직 관리자의 토큰 승인이 필요할 수도 있습니다."

    /// 응답을 디스크에 남기지 않는다
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    static func graphql(_ body: Data) async throws -> Data {
        try await send("graphql", body: body)
    }

    static func get(_ path: String) async throws -> Data {
        try await send(path, body: nil)
    }

    private static func send(_ path: String, body: Data?) async throws -> Data {
        guard let token = Token.read() else { throw Failure(text: "설정에서 GitHub 토큰을 넣어 주세요.") }
        guard let url = URL(string: "https://api.github.com/" + path) else { throw Failure(text: "주소가 잘못되었습니다.") }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return data
        case 401: throw Failure(text: "토큰이 만료되었거나 잘못되었습니다. 설정에서 다시 넣어 주세요.")
        case 403, 429: throw Failure(text: "GitHub가 요청을 거절했습니다. 토큰 권한이나 요청 한도를 확인해 주세요. 코드 \(code)")
        default: throw Failure(text: "GitHub에서 읽지 못했습니다. 코드 \(code)")
        }
    }
}
