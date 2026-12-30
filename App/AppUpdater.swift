#if os(macOS)
import AppKit
import Foundation

/// macOS 네이티브 업데이트 확인 및 안전한 1클릭 자동 업데이트(DMG 검증·교체·재시작).
@MainActor
final class AppUpdater {
    enum Status: String {
        case idle
        case checking
        case available
        case upToDate
        case downloading
        case verifying
        case installing
        case error
    }

    var onChange: ([String: Any]) -> Void = { _ in }

    private(set) var status: Status = .idle
    private(set) var release: AppUpdateRelease?
    private(set) var progress: Int = 0
    private(set) var checkedAt: String = ""
    private(set) var message: String = ""
    private var lastManual = false

    private let capturing: Bool
    private var scheduleTask: Task<Void, Never>?
    private var checking = false
    private var installing = false

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let apiSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0"
    }

    init(capturing: Bool) {
        self.capturing = capturing
    }

    /// 앱 실행 직후(7초 지연) 1회 확인하고 이후 6시간마다 백그라운드로 확인한다.
    func start() {
        guard !capturing else { return }
        scheduleTask?.cancel()
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            while !Task.isCancelled {
                await self?.checkForUpdates(manual: false)
                try? await Task.sleep(nanoseconds: UInt64(AppUpdate.checkIntervalSeconds * 1_000_000_000))
            }
        }
    }

    func stop() {
        scheduleTask?.cancel()
        scheduleTask = nil
    }

    func statePayload() -> [String: Any] {
        [
            "currentVersion": currentVersion,
            "status": status.rawValue,
            "latestVersion": release?.version.description ?? "",
            "tagName": release?.tagName ?? "",
            "releaseUrl": (release?.releaseURL ?? AppUpdate.latestReleasePageURL).absoluteString,
            "publishedAt": release?.publishedAt ?? "",
            "notes": release?.notes ?? "",
            "canAutoInstall": release != nil,
            "progress": progress,
            "checkedAt": checkedAt,
            "message": message,
            "manual": lastManual,
        ]
    }

    func publishState() {
        onChange(statePayload())
    }

    func openReleasePage(_ rawURL: String? = nil) {
        let target: URL
        if let rawURL, let valid = AppUpdate.validReleaseURL(rawURL) {
            target = valid
        } else if let release {
            target = release.releaseURL
        } else {
            target = AppUpdate.latestReleasePageURL
        }
        NSWorkspace.shared.open(target)
    }

    func checkForUpdates(manual: Bool) async {
        guard !capturing else {
            publishState()
            return
        }
        guard !checking, !installing else {
            publishState()
            return
        }
        checking = true
        lastManual = manual
        if manual {
            status = .checking
            message = "업데이트를 확인하는 중입니다…"
            publishState()
        }

        defer { checking = false }

        let result = await fetchLatestReleaseData()
        switch result {
        case .success(let data):
            checkedAt = Self.isoFormatter.string(from: Date())
            guard let parsed = AppUpdate.parseLatestRelease(from: data, platform: .macOS) else {
                if manual {
                    status = .upToDate
                    release = nil
                    message = "설치 가능한 새 릴리스를 찾지 못했습니다."
                    publishState()
                }
                return
            }
            let decision = AppUpdate.evaluate(currentVersion: currentVersion, latest: parsed)
            switch decision {
            case .available(let next), .skipped(let next):
                release = next
                status = .available
                progress = 0
                message = "\(next.tagName) 업데이트를 사용할 수 있습니다."
                publishState()
            case .upToDate:
                release = nil
                status = .upToDate
                progress = 0
                message = "현재 최신 버전(v\(currentVersion))입니다."
                publishState()
            }
        case .failure(let err):
            if manual {
                status = .error
                message = err.localizedDescription
                publishState()
            }
        }
    }

    func installUpdate() async {
        guard !capturing, !installing else { return }
        guard let targetRelease = release else {
            await checkForUpdates(manual: true)
            return
        }
        guard AppUpdate.validAssetURL(targetRelease.assetURL.absoluteString) != nil else {
            status = .error
            message = "허용되지 않은 다운로드 주소입니다."
            publishState()
            return
        }

        installing = true
        defer { installing = false }

        // 1. 실행 중인 앱의 서명(TeamIdentifier) 및 설치 경로 쓰기 가능 여부 사전 확인
        let runningBundleURL = Bundle.main.bundleURL.standardizedFileURL
        guard let preflight = await preflightInstallTarget(bundleURL: runningBundleURL) else {
            // 개발/미서명 빌드나 쓰기 불가 경로는 릴리스 페이지로 안전하게 폴백
            openReleasePage(targetRelease.releaseURL.absoluteString)
            return
        }

        // 2. 임시 작업 디렉터리 준비
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ghstatus-update-\(UUID().uuidString)", isDirectory: true)
        let dmgURL = tempRoot.appendingPathComponent(AppUpdatePlatform.macOS.assetName)
        let mountURL = tempRoot.appendingPathComponent("mount", isDirectory: true)
        let stageDir = tempRoot.appendingPathComponent("stage", isDirectory: true)
        let stagedAppURL = stageDir.appendingPathComponent("GH Status.app", isDirectory: true)

        var mounted = false
        var handoffLaunched = false
        defer {
            if mounted {
                let res = Self.runSync("/usr/bin/hdiutil", ["detach", mountURL.path, "-quiet"])
                if res.code != 0 {
                    _ = Self.runSync("/usr/bin/hdiutil", ["detach", mountURL.path, "-force", "-quiet"])
                }
            }
            if !handoffLaunched {
                try? FileManager.default.removeItem(at: tempRoot)
            }
        }

        do {
            try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: mountURL, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

            // 3. DMG 다운로드 (리다이렉트 포함 호스트 화이트리스트 검증)
            status = .downloading
            progress = 0
            message = "\(targetRelease.tagName) 다운로드 중…"
            publishState()

            try await downloadDMG(from: targetRelease.assetURL, to: dmgURL)

            // 4. DMG 마운트 및 엄격한 서명·공증·버전 검증
            status = .verifying
            progress = 100
            message = "서명 및 버전을 검증하는 중입니다…"
            publishState()

            let attach = await Self.runProcess("/usr/bin/hdiutil", [
                "attach", "-nobrowse", "-readonly", "-noautoopen",
                "-mountpoint", mountURL.path, dmgURL.path,
            ], timeout: 60)
            guard attach.code == 0 else {
                throw UpdateError.failed("DMG를 열지 못했습니다.")
            }
            mounted = true

            let mountedAppURL = mountURL.appendingPathComponent("GH Status.app", isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: mountedAppURL.path, isDirectory: &isDir), isDir.boolValue else {
                throw UpdateError.failed("DMG 안에서 GH Status.app을 찾지 못했습니다.")
            }
            // 심볼릭 링크로 마운트 밖을 가리키는 공격 차단
            let resourceValues = try mountedAppURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            if resourceValues.isSymbolicLink == true {
                throw UpdateError.failed("올바르지 않은 앱 번들 형식입니다.")
            }

            try await verifyMountedApp(
                mountedAppURL: mountedAppURL,
                expectedTeamID: preflight.teamID,
                expectedBundleID: preflight.bundleID,
                currentVersion: preflight.currentSemVer
            )

            // 5. 검증된 앱을 로컬 스테이징 폴더로 복사 후 즉시 DMG 언마운트
            status = .installing
            message = "업데이트를 적용하고 앱을 재시작합니다…"
            publishState()

            let copy = await Self.runProcess("/usr/bin/ditto", [mountedAppURL.path, stagedAppURL.path], timeout: 120)
            guard copy.code == 0 else {
                throw UpdateError.failed("업데이트 파일을 준비하지 못했습니다.")
            }

            let detach = await Self.runProcess("/usr/bin/hdiutil", ["detach", mountURL.path, "-quiet"], timeout: 30)
            if detach.code != 0 {
                _ = await Self.runProcess("/usr/bin/hdiutil", ["detach", mountURL.path, "-force", "-quiet"], timeout: 30)
            }
            mounted = false
            try? FileManager.default.removeItem(at: dmgURL)

            // 6. 분리된 /bin/sh 교체 스크립트 실행 후 현재 앱 종료
            try launchSwapScript(
                tempRoot: tempRoot,
                targetAppURL: runningBundleURL,
                stagedAppURL: stagedAppURL
            )
            handoffLaunched = true

            try? await Task.sleep(nanoseconds: 200_000_000)
            NSApp.terminate(nil)
        } catch {
            status = .error
            message = error.localizedDescription
            publishState()
        }
    }

    // MARK: - Pre-flight & Verification

    private struct PreflightInfo {
        let teamID: String
        let bundleID: String
        let currentSemVer: AppSemVer
    }

    private func preflightInstallTarget(bundleURL: URL) async -> PreflightInfo? {
        guard bundleURL.pathExtension == "app",
              let currentSemVer = AppSemVer.parse(currentVersion),
              let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            status = .error
            message = "현재 앱 번들 정보를 확인하지 못해 릴리스 페이지를 엽니다."
            publishState()
            return nil
        }

        // 실행 중인 앱의 TeamIdentifier 확인 (미서명 로컬 개발 빌드 보호)
        let signInfo = await Self.runProcess("/usr/bin/codesign", ["-dv", bundleURL.path], timeout: 15)
        let runningTeamID = Self.extractTeamIdentifier(from: signInfo.err + "\n" + signInfo.out)
        guard let runningTeamID, runningTeamID == AppUpdate.expectedTeamIdentifier else {
            status = .error
            message = "서명되지 않은 개발 빌드에서는 자동 업데이트를 적용하지 않습니다. 릴리스 페이지를 엽니다."
            publishState()
            return nil
        }

        // App Translocation / DerivedData / 읽기 전용 볼륨 등 쓰기 불가 위치 확인
        let path = bundleURL.path
        let parentPath = bundleURL.deletingLastPathComponent().path
        let fm = FileManager.default
        let isUnsafeLocation = path.contains("/AppTranslocation/")
            || path.contains("/DerivedData/")
            || path.hasPrefix("/Volumes/")
        guard !isUnsafeLocation,
              fm.isWritableFile(atPath: parentPath),
              fm.isWritableFile(atPath: path) else {
            status = .error
            message = "현재 위치(\(parentPath))에 쓰기 권한이 없어 릴리스 페이지를 엽니다."
            publishState()
            return nil
        }

        return PreflightInfo(teamID: runningTeamID, bundleID: bundleID, currentSemVer: currentSemVer)
    }

    private func verifyMountedApp(
        mountedAppURL: URL,
        expectedTeamID: String,
        expectedBundleID: String,
        currentVersion: AppSemVer
    ) async throws {
        // 1) codesign 무결성 검증
        let verify = await Self.runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", mountedAppURL.path], timeout: 30)
        guard verify.code == 0 else {
            throw UpdateError.failed("업데이트 앱의 코드 서명이 유효하지 않아 설치를 중단했습니다.")
        }

        // 2) TeamIdentifier 일치 검증
        let detail = await Self.runProcess("/usr/bin/codesign", ["-dv", mountedAppURL.path], timeout: 15)
        let mountedTeamID = Self.extractTeamIdentifier(from: detail.err + "\n" + detail.out)
        guard mountedTeamID == expectedTeamID else {
            throw UpdateError.failed("업데이트 앱의 서명 팀 ID가 일치하지 않아 설치를 중단했습니다.")
        }

        // 3) Apple 공증(Gatekeeper) 검증
        let spctl = await Self.runProcess("/usr/sbin/spctl", ["--assess", "--type", "execute", "--verbose", mountedAppURL.path], timeout: 30)
        guard spctl.code == 0 else {
            throw UpdateError.failed("업데이트 앱이 공증(Notarization) 검사를 통과하지 못해 설치를 중단했습니다.")
        }

        // 4) Info.plist BundleIdentifier & 버전 엄격 비교
        let plistURL = mountedAppURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw UpdateError.failed("업데이트 앱의 버전 정보를 읽지 못했습니다.")
        }
        let mountedBundleID = plist["CFBundleIdentifier"] as? String ?? ""
        guard mountedBundleID == expectedBundleID else {
            throw UpdateError.failed("업데이트 앱의 번들 ID가 일치하지 않습니다.")
        }
        let mountedVersionStr = plist["CFBundleShortVersionString"] as? String ?? ""
        guard let mountedVer = AppSemVer.parse(mountedVersionStr), mountedVer > currentVersion else {
            throw UpdateError.failed("업데이트 앱의 버전(\(mountedVersionStr))이 현재 버전보다 높지 않아 설치를 중단했습니다.")
        }
    }

    private static func extractTeamIdentifier(from text: String) -> String? {
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && value.lowercased() != "not set" {
                    return value
                }
            }
        }
        return nil
    }

    // MARK: - Swap Script

    private func launchSwapScript(tempRoot: URL, targetAppURL: URL, stagedAppURL: URL) throws {
        let scriptURL = tempRoot.appendingPathComponent("swap.sh")
        let script = """
        #!/bin/sh
        set -u
        PID="$1"
        TARGET="$2"
        STAGED="$3"
        TMP_ROOT="$4"
        BACKUP="${TARGET}.old.$$"

        i=0
        while kill -0 "$PID" 2>/dev/null; do
          if [ "$i" -ge 150 ]; then
            rm -rf "$TMP_ROOT"
            exit 1
          fi
          sleep 0.2
          i=$((i + 1))
        done

        if ! mv "$TARGET" "$BACKUP"; then
          rm -rf "$TMP_ROOT"
          exit 1
        fi

        if ! mv "$STAGED" "$TARGET"; then
          mv "$BACKUP" "$TARGET" 2>/dev/null || true
          rm -rf "$TMP_ROOT"
          exit 1
        fi

        rm -rf "$BACKUP" 2>/dev/null || true

        WIDGET="$TARGET/Contents/PlugIns/GHStatusWidget.appex"
        if [ -d "$WIDGET" ]; then
          /usr/bin/pluginkit -a "$WIDGET" >/dev/null 2>&1 || true
        fi

        /usr/bin/open -n "$TARGET" >/dev/null 2>&1 || /usr/bin/open "$TARGET" >/dev/null 2>&1 || true
        rm -rf "$TMP_ROOT"
        """
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            targetAppURL.path,
            stagedAppURL.path,
            tempRoot.path,
        ]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    // MARK: - Network

    private enum UpdateError: LocalizedError {
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let msg): return msg
            }
        }
    }

    private func fetchLatestReleaseData() async -> Result<Data, UpdateError> {
        // 기존 gh 로그인 인증을 우선 재사용해 미인증 60/hr 제한을 회피한다
        let viaGh = await Gh.latestRelease()
        if viaGh.code == 0, !viaGh.out.isEmpty {
            return .success(Data(viaGh.out.utf8))
        }

        // gh가 없거나 실패하면 공개 GitHub Releases API로 폴백한다
        var req = URLRequest(url: AppUpdate.latestAPIURL)
        req.httpMethod = "GET"
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("GH-Status/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await Self.apiSession.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.failed("업데이트 서버 응답을 확인하지 못했습니다."))
            }
            switch http.statusCode {
            case 200:
                return .success(data)
            case 403:
                return .failure(.failed("GitHub API 요청 한도를 초과했습니다. 잠시 후 다시 시도해 주세요."))
            case 404:
                return .failure(.failed("게시된 릴리스를 찾지 못했습니다."))
            default:
                return .failure(.failed("업데이트 확인 실패 (HTTP \(http.statusCode))"))
            }
        } catch {
            return .failure(.failed("네트워크 연결을 확인한 뒤 다시 시도해 주세요."))
        }
    }

    private func downloadDMG(from url: URL, to destination: URL) async throws {
        let delegate = SafeDownloadDelegate(destination: destination) { [weak self] pct in
            Task { @MainActor in
                guard let self, self.status == .downloading else { return }
                if pct != self.progress {
                    self.progress = pct
                    self.message = "\(self.release?.tagName ?? "") 다운로드 중… \(pct)%"
                    self.publishState()
                }
            }
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 600
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil

        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("GH-Status/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        _ = try await delegate.download(request: req, using: session)
    }

    // MARK: - Subprocess helpers

    private struct ProcessReply: Sendable {
        let code: Int32
        let out: String
        let err: String
    }

    private nonisolated static func runProcess(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> ProcessReply {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                done.resume(returning: runSync(executable, arguments, timeout: timeout))
            }
        }
    }

    private nonisolated static func runSync(_ executable: String, _ arguments: [String], timeout: TimeInterval = 30) -> ProcessReply {
        let task = Process()
        let out = Pipe()
        let err = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.standardOutput = out
        task.standardError = err
        do {
            try task.run()
        } catch {
            return ProcessReply(code: 1, out: "", err: error.localizedDescription)
        }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler {
            if task.isRunning { task.terminate() }
        }
        timer.resume()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        timer.cancel()
        return ProcessReply(
            code: task.terminationStatus,
            out: String(decoding: outData, as: UTF8.self),
            err: String(decoding: errData, as: UTF8.self)
        )
    }
}

/// 모든 HTTP 리다이렉트 대상 호스트를 화이트리스트로 검증하면서 진행률을 보고하는 다운로더.
private final class SafeDownloadDelegate: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate {
    private let destination: URL
    private let onProgress: (Int) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var rejectedRedirect = false
    private var lastReportedPct = -1

    init(destination: URL, onProgress: @escaping (Int) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func download(request: URLRequest, using session: URLSession) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url?.absoluteString, AppUpdate.validAssetURL(target) != nil else {
            rejectedRedirect = true
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let pct = min(99, max(0, Int((Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) * 100.0)))
        if pct >= lastReportedPct + 2 || pct == 0 {
            lastReportedPct = pct
            onProgress(pct)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let cont = continuation else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            continuation = nil
            cont.resume(throwing: NSError(domain: "AppUpdater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "업데이트 파일 다운로드 실패 (HTTP \(http.statusCode))",
            ]))
            return
        }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            continuation = nil
            cont.resume(returning: destination)
        } catch {
            continuation = nil
            cont.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let cont = continuation else { return }
        continuation = nil
        if rejectedRedirect {
            cont.resume(throwing: NSError(domain: "AppUpdater", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "허용되지 않은 다운로드 리다이렉트가 차단되었습니다.",
            ]))
            return
        }
        let err = error ?? NSError(domain: "AppUpdater", code: -1, userInfo: [
            NSLocalizedDescriptionKey: "업데이트 파일을 다운로드하지 못했습니다.",
        ])
        cont.resume(throwing: err)
    }
}
#endif
