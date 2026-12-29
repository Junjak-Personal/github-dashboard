import AppKit
import Foundation

/// macOS 네이티브 HTTP 헬스 체크. WebView의 CORS/CSP 제약을 우회해 정확한 상태 코드와 응답 시간을 측정한다.
enum ServiceProbe {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// 허용된 http/https 서비스 주소만 기본 브라우저로 연다.
    @MainActor
    static func open(_ rawURL: String) {
        guard let url = ServiceHealth.validURL(rawURL) else { return }
        NSWorkspace.shared.open(url)
    }

    /// 여러 서비스 엔드포인트를 병렬로 점검해 브리지 JSON 배열로 돌려준다.
    static func probeMany(_ rawURLs: [String]) async -> [[String: Any]] {
        let urls = Array(rawURLs.prefix(ServiceHealth.maxEndpoints))
        if let mocked = captureMock(for: urls) {
            return mocked
        }
        return await withTaskGroup(of: (Int, [String: Any]).self) { group in
            for (index, raw) in urls.enumerated() {
                group.addTask {
                    let result = await probe(raw)
                    return (index, ServiceHealth.bridgeDictionary(result))
                }
            }
            var ordered = Array<[String: Any]?>(repeating: nil, count: urls.count)
            for await (index, dict) in group {
                ordered[index] = dict
            }
            return ordered.compactMap { $0 }
        }
    }

    static func probe(_ rawURL: String) async -> ServiceProbeResult {
        await ServiceHealth.probe(rawURL) { url in
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = 10
            request.setValue("application/json, text/html;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("GH-Status/1.0", forHTTPHeaderField: "User-Agent")

            let started = DispatchTime.now().uptimeNanoseconds
            do {
                let (bytes, response) = try await session.bytes(for: request)
                let headerElapsed = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
                guard let http = response as? HTTPURLResponse else {
                    return ServiceRawResponse(httpStatus: nil, body: nil, contentType: nil, latencyMs: headerElapsed, error: "HTTP 응답 아님")
                }
                let contentType = http.value(forHTTPHeaderField: "Content-Type")
                var body: Data?
                if ServiceHealth.shouldInspectBody(url: url, contentType: contentType) {
                    var buffer = Data()
                    buffer.reserveCapacity(512)
                    for try await byte in bytes {
                        buffer.append(byte)
                        if buffer.count >= ServiceHealth.maxBodyBytes { break }
                    }
                    body = buffer
                }
                let totalElapsed = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
                return ServiceRawResponse(
                    httpStatus: http.statusCode,
                    body: body,
                    contentType: contentType,
                    latencyMs: max(headerElapsed, totalElapsed),
                    error: nil
                )
            } catch {
                let elapsed = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
                return ServiceRawResponse(
                    httpStatus: nil,
                    body: nil,
                    contentType: nil,
                    latencyMs: elapsed,
                    error: describe(error)
                )
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        guard let urlError = error as? URLError else { return "연결 실패" }
        switch urlError.code {
        case .timedOut:
            return "시간 초과"
        case .cannotFindHost, .dnsLookupFailed:
            return "DNS 오류"
        case .cannotConnectToHost:
            return "연결 거부"
        case .notConnectedToInternet, .networkConnectionLost:
            return "네트워크 오류"
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return "TLS 오류"
        default:
            return "연결 실패"
        }
    }

    /// --capture 빌드 검사에서는 외부 네트워크에 의존하지 않고 FAKE_GH_DATA/services.json을 사용한다.
    private static func captureMock(for urls: [String]) -> [[String: Any]]? {
        guard CommandLine.arguments.contains("--capture"),
              let dir = ProcessInfo.processInfo.environment["FAKE_GH_DATA"] else { return nil }
        let file = URL(fileURLWithPath: dir).appendingPathComponent("services.json")
        guard let data = try? Data(contentsOf: file),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var byURL: [String: [String: Any]] = [:]
        for row in rows {
            if let u = row["url"] as? String { byURL[u] = row }
        }
        let now = ISO8601DateFormatter().string(from: Date())
        return urls.map { raw in
            if var hit = byURL[raw] {
                hit["checkedAt"] = now
                return hit
            }
            return ["url": raw, "status": "up", "httpStatus": 200, "latencyMs": 95, "checkedAt": now]
        }
    }
}
