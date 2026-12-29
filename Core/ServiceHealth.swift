import Foundation

/// 개인 서비스 헬스 체크 대상 엔드포인트.
struct ServiceEndpoint: Codable, Equatable, Hashable, Identifiable {
    var id: String { url }
    var name: String
    var url: String

    static let defaults: [ServiceEndpoint] = [
        ServiceEndpoint(name: "Picblog", url: "https://picblog.marunaru.com/"),
        ServiceEndpoint(name: "NiVoca Web", url: "https://nivoca.marunaru.com/"),
        ServiceEndpoint(name: "NiVoca API", url: "https://nivoca-api.marunaru.com/actuator/health"),
        ServiceEndpoint(name: "Memo", url: "https://memo.jun-devlog.win/"),
        ServiceEndpoint(name: "Blog", url: "https://www.jun-devlog.win/"),
        ServiceEndpoint(name: "Nagoya Trip", url: "https://nagoya-trip.jun-devlog.win/"),
    ]
}

/// 서비스 응답 상태: 정상(up), 지연·주의(degraded), 장애(down).
enum ServiceHealthStatus: String, Codable, Equatable {
    case up
    case degraded
    case down
}

/// 플랫폼별 HTTP 호출 결과 원시 값.
struct ServiceRawResponse: Equatable {
    var httpStatus: Int?
    var body: Data?
    var contentType: String?
    var latencyMs: Int
    var error: String?
}

/// 화면 브리지와 테스트에서 공통으로 쓰는 서비스 헬스 체크 결과.
struct ServiceProbeResult: Codable, Equatable {
    var url: String
    var status: ServiceHealthStatus
    var httpStatus: Int?
    var latencyMs: Int
    var detail: String?
    var checkedAt: Date
}

/// 개인 서비스 URL 검증, Actuator JSON 해석, 상태 판정 로직.
enum ServiceHealth {
    /// 응답 지연(degraded)으로 간주하는 임계값(ms)
    static let slowThresholdMs = 2000
    /// Actuator 등 JSON 본문을 읽을 최대 바이트 수
    static let maxBodyBytes = 8192
    /// 한 번에 점검할 최대 서비스 수
    static let maxEndpoints = 50

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// http/https 절대 URL만 허용한다(계정 정보·제어 문자·과도한 길이 차단).
    static func validURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2048 else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value != 0x7F }) else { return nil }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else {
            return nil
        }
        return url
    }

    /// Spring Boot Actuator(/actuator/health) 같은 JSON의 최상위 status 필드를 추출한다.
    static func parseActuatorStatus(from data: Data?) -> String? {
        guard let data, !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["status"] as? String else {
            return nil
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 응답 코드, Actuator 상태, 지연 시간, 오류 메시지를 바탕으로 최종 상태를 판정한다.
    static func evaluate(
        httpStatus: Int?,
        actuatorStatus: String?,
        latencyMs: Int,
        error: String?
    ) -> (status: ServiceHealthStatus, detail: String?) {
        if let error, !error.isEmpty {
            return (.down, error)
        }
        guard let code = httpStatus else {
            return (.down, "응답 없음")
        }
        let slow = latencyMs >= slowThresholdMs
        if let actuator = actuatorStatus, !actuator.isEmpty {
            if actuator == "UP" && (200..<300).contains(code) {
                return (slow ? .degraded : .up, "UP")
            }
            if actuator == "DOWN" || actuator == "OUT_OF_SERVICE" || code >= 400 || code < 200 {
                return (.down, actuator)
            }
            return (.degraded, actuator)
        }
        if (200..<400).contains(code) {
            return (slow ? .degraded : .up, nil)
        }
        return (.down, nil)
    }

    /// Content-Type 또는 경로가 health JSON일 때만 본문을 파싱할지 판단한다.
    static func shouldInspectBody(url: URL, contentType: String?) -> Bool {
        if let ct = contentType?.lowercased(), ct.contains("json") {
            return true
        }
        return url.path.lowercased().contains("health")
    }

    /// 플랫폼 전송 함수(fetch)를 주입받아 서비스 하나를 점검한다.
    static func probe(
        _ rawURL: String,
        now: Date = Date(),
        fetch: @Sendable (URL) async -> ServiceRawResponse
    ) async -> ServiceProbeResult {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = validURL(trimmed) else {
            return ServiceProbeResult(
                url: trimmed,
                status: .down,
                httpStatus: nil,
                latencyMs: 0,
                detail: "올바르지 않은 URL",
                checkedAt: now
            )
        }
        let raw = await fetch(url)
        let actuator = shouldInspectBody(url: url, contentType: raw.contentType)
            ? parseActuatorStatus(from: raw.body)
            : nil
        let judged = evaluate(
            httpStatus: raw.httpStatus,
            actuatorStatus: actuator,
            latencyMs: max(0, raw.latencyMs),
            error: raw.error
        )
        return ServiceProbeResult(
            url: trimmed,
            status: judged.status,
            httpStatus: raw.httpStatus,
            latencyMs: max(0, raw.latencyMs),
            detail: judged.detail,
            checkedAt: now
        )
    }

    /// 브리지 JSON 직렬화용 딕셔너리 변환.
    static func bridgeDictionary(_ result: ServiceProbeResult) -> [String: Any] {
        var dict: [String: Any] = [
            "url": result.url,
            "status": result.status.rawValue,
            "latencyMs": result.latencyMs,
            "checkedAt": isoFormatter.string(from: result.checkedAt),
        ]
        if let code = result.httpStatus { dict["httpStatus"] = code }
        if let detail = result.detail { dict["detail"] = detail }
        return dict
    }
}
