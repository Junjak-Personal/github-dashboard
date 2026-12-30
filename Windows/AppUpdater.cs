using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace GHStatus
{
    /// <summary>엄격한 SemVer(major.minor.patch) 비교기. Core/AppUpdate.swift와 동일한 규칙을 따른다.</summary>
    readonly struct AppSemVer : IComparable<AppSemVer>, IEquatable<AppSemVer>
    {
        public int Major { get; }
        public int Minor { get; }
        public int Patch { get; }

        public AppSemVer(int major, int minor, int patch)
        {
            Major = major;
            Minor = minor;
            Patch = patch;
        }

        public override string ToString() => Major + "." + Minor + "." + Patch;

        public static AppSemVer? Parse(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var s = raw!.Trim();
            if (s.StartsWith("v", StringComparison.OrdinalIgnoreCase))
                s = s.Substring(1);
            var parts = s.Split('.');
            if (parts.Length != 3) return null;
            var nums = new int[3];
            for (var i = 0; i < 3; i++)
            {
                var p = parts[i];
                if (p.Length == 0 || (p.Length > 1 && p[0] == '0')) return null;
                foreach (var ch in p)
                {
                    if (ch < '0' || ch > '9') return null;
                }
                if (!int.TryParse(p, out var val) || val < 0) return null;
                nums[i] = val;
            }
            return new AppSemVer(nums[0], nums[1], nums[2]);
        }

        public int CompareTo(AppSemVer other)
        {
            if (Major != other.Major) return Major.CompareTo(other.Major);
            if (Minor != other.Minor) return Minor.CompareTo(other.Minor);
            return Patch.CompareTo(other.Patch);
        }

        public bool Equals(AppSemVer other) => Major == other.Major && Minor == other.Minor && Patch == other.Patch;
        public override bool Equals(object? obj) => obj is AppSemVer other && Equals(other);
        public override int GetHashCode() => (Major * 397 ^ Minor) * 397 ^ Patch;
        public static bool operator >(AppSemVer a, AppSemVer b) => a.CompareTo(b) > 0;
        public static bool operator <(AppSemVer a, AppSemVer b) => a.CompareTo(b) < 0;
    }

    sealed class AppUpdateRelease
    {
        public AppSemVer Version { get; }
        public string TagName { get; }
        public Uri ReleaseUrl { get; }
        public string PublishedAt { get; }
        public string Notes { get; }
        public string AssetName { get; }
        public Uri AssetUrl { get; }

        public AppUpdateRelease(AppSemVer version, string tagName, Uri releaseUrl, string publishedAt, string notes, string assetName, Uri assetUrl)
        {
            Version = version;
            TagName = tagName;
            ReleaseUrl = releaseUrl;
            PublishedAt = publishedAt;
            Notes = notes;
            AssetName = assetName;
            AssetUrl = assetUrl;
        }
    }

    /// <summary>Windows 네이티브 업데이트 확인 및 안전한 1클릭 자동 업데이트(Zip-Slip 방지·분리 스크립트 교체·재시작).</summary>
    sealed class AppUpdater
    {
        public const string Repo = "Junjak-Personal/github-dashboard";
        public const string WindowsAssetName = "GH-Status-windows.zip";
        static readonly Uri LatestApiUri = new Uri("https://api.github.com/repos/" + Repo + "/releases/latest");
        static readonly Uri LatestReleasePageUri = new Uri("https://github.com/" + Repo + "/releases/latest");
        static readonly TimeSpan CheckInterval = TimeSpan.FromHours(6);
        static readonly HashSet<string> ExactAllowedHosts = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com",
        };

        static readonly HttpClient ApiClient = CreateClient(TimeSpan.FromSeconds(15), allowAutoRedirect: true);
        static readonly HttpClient DownloadClient = CreateClient(TimeSpan.FromMinutes(10), allowAutoRedirect: false);

        readonly bool capturing;
        readonly Action<Dictionary<string, object>> onChange;
        readonly object gate = new object();
        CancellationTokenSource? loopCts;

        string status = "idle";
        AppUpdateRelease? release;
        int progress;
        string checkedAt = "";
        string message = "";
        bool lastManual;
        bool checking;
        bool installing;

        public string CurrentVersion { get; }

        public AppUpdater(bool capturing, Action<Dictionary<string, object>> onChange)
        {
            this.capturing = capturing;
            this.onChange = onChange;
            CurrentVersion = ReadCurrentVersion();
        }

        static HttpClient CreateClient(TimeSpan timeout, bool allowAutoRedirect)
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            var handler = new HttpClientHandler
            {
                UseCookies = false,
                AllowAutoRedirect = allowAutoRedirect,
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate,
            };
            var client = new HttpClient(handler) { Timeout = timeout };
            client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "GH-Status/" + ReadCurrentVersion());
            return client;
        }

        static string ReadCurrentVersion()
        {
            var asm = typeof(AppUpdater).Assembly;
            var info = asm.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
            if (!string.IsNullOrWhiteSpace(info))
            {
                var clean = info!.Split('+')[0].Trim();
                if (AppSemVer.Parse(clean).HasValue) return clean;
            }
            var v = asm.GetName().Version;
            if (v != null)
            {
                return v.Major + "." + v.Minor + "." + Math.Max(0, v.Build);
            }
            return "0.0.0";
        }

        public static bool IsAllowedAssetHost(string host)
        {
            if (string.IsNullOrEmpty(host)) return false;
            var lower = host.ToLowerInvariant();
            if (lower.StartsWith(".", StringComparison.Ordinal) || lower.EndsWith(".", StringComparison.Ordinal) || lower.Contains(".."))
                return false;
            if (ExactAllowedHosts.Contains(lower)) return true;
            const string suffix = ".githubusercontent.com";
            if (!lower.EndsWith(suffix, StringComparison.Ordinal)) return false;
            var prefix = lower.Substring(0, lower.Length - suffix.Length);
            if (prefix.Length == 0 || prefix[0] == '-' || prefix[prefix.Length - 1] == '-') return false;
            foreach (var ch in prefix)
            {
                var ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-' || ch == '.';
                if (!ok) return false;
            }
            return true;
        }

        public static Uri? ValidAssetUrl(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var trimmed = raw!.Trim();
            if (trimmed.Length == 0 || trimmed.Length > 2048) return null;
            foreach (var ch in trimmed)
                if (ch < 0x21 || ch == 0x7F) return null;
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return null;
            if (uri.Scheme != Uri.UriSchemeHttps || !uri.IsDefaultPort || !string.IsNullOrEmpty(uri.UserInfo)) return null;
            if (!IsAllowedAssetHost(uri.Host)) return null;
            return uri;
        }

        public static Uri? ValidReleaseUrl(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var trimmed = raw!.Trim();
            if (trimmed.Length == 0 || trimmed.Length > 2048) return null;
            foreach (var ch in trimmed)
                if (ch < 0x21 || ch == 0x7F) return null;
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return null;
            if (uri.Scheme != Uri.UriSchemeHttps || !uri.IsDefaultPort || !string.IsNullOrEmpty(uri.UserInfo)) return null;
            if (!string.Equals(uri.Host, "github.com", StringComparison.OrdinalIgnoreCase)) return null;
            if (!uri.AbsolutePath.StartsWith("/" + Repo + "/releases/", StringComparison.OrdinalIgnoreCase)) return null;
            return uri;
        }

        public void Start()
        {
            if (capturing) return;
            Stop();
            loopCts = new CancellationTokenSource();
            var ct = loopCts.Token;
            _ = Task.Run(async () =>
            {
                try
                {
                    await Task.Delay(TimeSpan.FromSeconds(7), ct).ConfigureAwait(false);
                    while (!ct.IsCancellationRequested)
                    {
                        await CheckForUpdatesAsync(false).ConfigureAwait(false);
                        await Task.Delay(CheckInterval, ct).ConfigureAwait(false);
                    }
                }
                catch (TaskCanceledException) { }
            }, ct);
        }

        public void Stop()
        {
            var cts = Interlocked.Exchange(ref loopCts, null);
            if (cts != null)
            {
                try { cts.Cancel(); } catch (ObjectDisposedException) { }
                cts.Dispose();
            }
        }

        public Dictionary<string, object> StatePayload()
        {
            lock (gate)
            {
                return new Dictionary<string, object>
                {
                    ["currentVersion"] = CurrentVersion,
                    ["status"] = status,
                    ["latestVersion"] = release != null ? release.Version.ToString() : "",
                    ["tagName"] = release != null ? release.TagName : "",
                    ["releaseUrl"] = (release != null ? release.ReleaseUrl : LatestReleasePageUri).AbsoluteUri,
                    ["publishedAt"] = release != null ? release.PublishedAt : "",
                    ["notes"] = release != null ? release.Notes : "",
                    ["canAutoInstall"] = release != null,
                    ["progress"] = progress,
                    ["checkedAt"] = checkedAt,
                    ["message"] = message,
                    ["manual"] = lastManual,
                };
            }
        }

        public void PublishState() => onChange(StatePayload());

        public void OpenReleasePage(string? rawUrl = null)
        {
            Uri target;
            var valid = ValidReleaseUrl(rawUrl);
            if (valid != null) target = valid;
            else
            {
                lock (gate)
                {
                    target = release != null ? release.ReleaseUrl : LatestReleasePageUri;
                }
            }
            Process.Start(new ProcessStartInfo(target.AbsoluteUri) { UseShellExecute = true });
        }

        public async Task CheckForUpdatesAsync(bool manual)
        {
            if (capturing)
            {
                PublishState();
                return;
            }
            lock (gate)
            {
                if (checking || installing)
                {
                    PublishState();
                    return;
                }
                checking = true;
                lastManual = manual;
                if (manual)
                {
                    status = "checking";
                    message = "업데이트를 확인하는 중입니다…";
                }
            }
            if (manual) PublishState();

            try
            {
                var (ok, body, error) = await FetchLatestReleaseJsonAsync().ConfigureAwait(false);
                if (!ok || string.IsNullOrEmpty(body))
                {
                    if (manual)
                    {
                        lock (gate)
                        {
                            status = "error";
                            message = error ?? "업데이트 확인에 실패했습니다.";
                        }
                        PublishState();
                    }
                    return;
                }

                var nowIso = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ");
                var parsed = ParseLatestRelease(body!);
                var current = AppSemVer.Parse(CurrentVersion);

                lock (gate)
                {
                    checkedAt = nowIso;
                    if (parsed == null || !current.HasValue)
                    {
                        if (manual)
                        {
                            release = null;
                            status = "upToDate";
                            progress = 0;
                            message = "설치 가능한 새 릴리스를 찾지 못했습니다.";
                        }
                        else return;
                    }
                    else if (parsed.Version > current.Value)
                    {
                        release = parsed;
                        status = "available";
                        progress = 0;
                        message = parsed.TagName + " 업데이트를 사용할 수 있습니다.";
                    }
                    else
                    {
                        release = null;
                        status = "upToDate";
                        progress = 0;
                        message = "현재 최신 버전(v" + CurrentVersion + ")입니다.";
                    }
                }
                PublishState();
            }
            finally
            {
                lock (gate) { checking = false; }
            }
        }

        public async Task InstallUpdateAsync(Action requestQuit)
        {
            if (capturing) return;

            AppUpdateRelease? targetRelease;
            lock (gate)
            {
                if (installing) return;
                targetRelease = release;
                if (targetRelease != null) installing = true;
            }
            if (targetRelease == null)
            {
                await CheckForUpdatesAsync(true).ConfigureAwait(false);
                return;
            }

            string? tempRoot = null;
            var handoffLaunched = false;
            try
            {
                if (ValidAssetUrl(targetRelease.AssetUrl.AbsoluteUri) == null)
                {
                    SetState("error", 0, "허용되지 않은 다운로드 주소입니다.");
                    return;
                }

                // 1. 현재 실행 폴더 쓰기 권한 사전 확인 (쓰기 불가 시 릴리스 페이지로 안전 폴백)
                var appDir = Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                if (!CanWriteDirectory(appDir))
                {
                    SetState("error", 0, "현재 설치 폴더에 쓰기 권한이 없어 릴리스 페이지를 엽니다.");
                    OpenReleasePage(targetRelease.ReleaseUrl.AbsoluteUri);
                    return;
                }

                // 2. 임시 스테이징 폴더 생성 및 zip 다운로드 (TLS 1.2+, 모든 리다이렉트 호스트 검증)
                tempRoot = Path.Combine(Path.GetTempPath(), "ghstatus-update-" + Guid.NewGuid().ToString("N"));
                var zipPath = Path.Combine(tempRoot, WindowsAssetName);
                var extractDir = Path.Combine(tempRoot, "extract");
                Directory.CreateDirectory(tempRoot);
                Directory.CreateDirectory(extractDir);

                SetState("downloading", 0, targetRelease.TagName + " 다운로드 중…");
                await DownloadAssetSafelyAsync(targetRelease.AssetUrl, zipPath, pct =>
                {
                    SetState("downloading", pct, targetRelease.TagName + " 다운로드 중… " + pct + "%");
                }).ConfigureAwait(false);

                // 3. Zip-Slip 방지 압축 해제 및 레이아웃/버전 검증
                SetState("verifying", 100, "업데이트 패키지를 검증하는 중입니다…");
                ExtractZipSafely(zipPath, extractDir);

                var payloadDir = LocateAndVerifyPayload(extractDir, targetRelease.Version);

                // 4. 분리된 숨김 PowerShell 스크립트로 안전 교체 후 재실행
                SetState("installing", 100, "업데이트를 적용하고 앱을 재시작합니다…");
                LaunchUpdaterScript(tempRoot, payloadDir, appDir);
                handoffLaunched = true;

                await Task.Delay(200).ConfigureAwait(false);
                requestQuit();
            }
            catch (Exception ex)
            {
                SetState("error", 0, string.IsNullOrWhiteSpace(ex.Message) ? "업데이트를 설치하지 못했습니다." : ex.Message);
            }
            finally
            {
                if (!handoffLaunched && tempRoot != null)
                {
                    try { Directory.Delete(tempRoot, true); } catch (Exception) { }
                }
                lock (gate) { installing = false; }
            }
        }

        void SetState(string nextStatus, int nextProgress, string nextMessage)
        {
            lock (gate)
            {
                status = nextStatus;
                progress = nextProgress;
                message = nextMessage;
            }
            PublishState();
        }

        static bool CanWriteDirectory(string dir)
        {
            try
            {
                var probe = Path.Combine(dir, ".ghstatus-write-" + Guid.NewGuid().ToString("N") + ".tmp");
                File.WriteAllBytes(probe, new byte[] { 0 });
                File.Delete(probe);
                return true;
            }
            catch (Exception)
            {
                return false;
            }
        }

        async Task<(bool Ok, string? Body, string? Error)> FetchLatestReleaseJsonAsync()
        {
            // 기존 gh 로그인 인증을 우선 재사용해 미인증 60/hr 제한을 회피한다
            try
            {
                var viaGh = await Gh.LatestRelease().ConfigureAwait(false);
                if ((int)viaGh["code"] == 0)
                {
                    var stdout = viaGh["stdout"] as string;
                    if (!string.IsNullOrWhiteSpace(stdout)) return (true, stdout, null);
                }
            }
            catch (Exception) { }

            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, LatestApiUri);
                req.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
                req.Headers.TryAddWithoutValidation("X-GitHub-Api-Version", "2022-11-28");
                using var res = await ApiClient.SendAsync(req).ConfigureAwait(false);
                var code = (int)res.StatusCode;
                if (code == 200)
                {
                    var body = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                    return (true, body, null);
                }
                if (code == 403) return (false, null, "GitHub API 요청 한도를 초과했습니다. 잠시 후 다시 시도해 주세요.");
                if (code == 404) return (false, null, "게시된 릴리스를 찾지 못했습니다.");
                return (false, null, "업데이트 확인 실패 (HTTP " + code + ")");
            }
            catch (Exception)
            {
                return (false, null, "네트워크 연결을 확인한 뒤 다시 시도해 주세요.");
            }
        }

        static AppUpdateRelease? ParseLatestRelease(string jsonText)
        {
            try
            {
                var ser = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
                if (!(ser.DeserializeObject(jsonText) is Dictionary<string, object> obj)) return null;
                if (obj.TryGetValue("draft", out var rawDraft) && rawDraft is bool isDraft && isDraft) return null;
                if (obj.TryGetValue("prerelease", out var rawPre) && rawPre is bool isPre && isPre) return null;

                var tagName = (obj.TryGetValue("tag_name", out var rawTag) ? rawTag as string : null)?.Trim();
                var version = AppSemVer.Parse(tagName);
                if (!version.HasValue || string.IsNullOrEmpty(tagName)) return null;

                var rawHtml = obj.TryGetValue("html_url", out var h) ? h as string : null;
                var releaseUrl = ValidReleaseUrl(rawHtml) ?? LatestReleasePageUri;
                var publishedAt = (obj.TryGetValue("published_at", out var pub) ? pub as string : null)?.Trim() ?? "";
                var notes = SummarizeNotes(obj.TryGetValue("body", out var bodyObj) ? bodyObj as string : null);

                if (!obj.TryGetValue("assets", out var rawAssets)) return null;
                var assets = rawAssets as object[] ?? (rawAssets as ArrayList)?.ToArray();
                if (assets == null) return null;

                foreach (var entry in assets)
                {
                    if (!(entry is Dictionary<string, object> asset)) continue;
                    var name = asset.TryGetValue("name", out var n) ? n as string : null;
                    if (!string.Equals(name, WindowsAssetName, StringComparison.Ordinal)) continue;
                    var rawDl = asset.TryGetValue("browser_download_url", out var d) ? d as string : null;
                    var assetUrl = ValidAssetUrl(rawDl);
                    if (assetUrl == null) return null;
                    return new AppUpdateRelease(version.Value, tagName!, releaseUrl, publishedAt, notes, WindowsAssetName, assetUrl);
                }
            }
            catch (Exception) { }
            return null;
        }

        static string SummarizeNotes(string? raw, int maxLength = 220)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "";
            var lines = raw!.Replace("\r\n", "\n").Split('\n')
                .Select(l => l.Trim())
                .Where(l => l.Length > 0
                    && !l.StartsWith("<!--", StringComparison.Ordinal)
                    && !l.StartsWith("**Full Changelog**", StringComparison.Ordinal)
                    && !l.StartsWith("Full Changelog", StringComparison.Ordinal))
                .Select(l => l.TrimStart('#', '-', '*', '•', ' ').Trim())
                .Where(l => l.Length > 0)
                .Take(3)
                .ToArray();
            if (lines.Length == 0) return "";
            var joined = string.Join(" · ", lines);
            if (joined.Length <= maxLength) return joined;
            return joined.Substring(0, Math.Max(1, maxLength - 1)).TrimEnd() + "…";
        }

        static async Task DownloadAssetSafelyAsync(Uri initialUrl, string destPath, Action<int> onProgress)
        {
            var currentUri = initialUrl;
            for (var hop = 0; hop < 6; hop++)
            {
                if (ValidAssetUrl(currentUri.AbsoluteUri) == null)
                    throw new InvalidOperationException("허용되지 않은 다운로드 리다이렉트가 차단되었습니다.");

                using var req = new HttpRequestMessage(HttpMethod.Get, currentUri);
                using var res = await DownloadClient.SendAsync(req, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
                var code = (int)res.StatusCode;
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)
                {
                    var loc = res.Headers.Location;
                    if (loc == null) throw new InvalidOperationException("리다이렉트 주소가 비어 있습니다.");
                    var nextUri = loc.IsAbsoluteUri ? loc : new Uri(currentUri, loc);
                    if (ValidAssetUrl(nextUri.AbsoluteUri) == null)
                        throw new InvalidOperationException("허용되지 않은 다운로드 리다이렉트가 차단되었습니다.");
                    currentUri = nextUri;
                    continue;
                }
                if (code < 200 || code >= 300)
                    throw new InvalidOperationException("업데이트 파일 다운로드 실패 (HTTP " + code + ")");

                var totalBytes = res.Content.Headers.ContentLength ?? -1L;
                using var src = await res.Content.ReadAsStreamAsync().ConfigureAwait(false);
                using var dst = File.Create(destPath);
                var buffer = new byte[65536];
                long readTotal = 0;
                var lastPct = -1;
                while (true)
                {
                    var n = await src.ReadAsync(buffer, 0, buffer.Length).ConfigureAwait(false);
                    if (n <= 0) break;
                    await dst.WriteAsync(buffer, 0, n).ConfigureAwait(false);
                    readTotal += n;
                    if (totalBytes > 0)
                    {
                        var pct = (int)Math.Min(99, Math.Max(0, (readTotal * 100L) / totalBytes));
                        if (pct >= lastPct + 2 || pct == 0)
                        {
                            lastPct = pct;
                            onProgress(pct);
                        }
                    }
                }
                return;
            }
            throw new InvalidOperationException("리다이렉트 횟수가 너무 많습니다.");
        }

        static void ExtractZipSafely(string zipPath, string extractDir)
        {
            var fullRoot = Path.GetFullPath(extractDir);
            if (!fullRoot.EndsWith(Path.DirectorySeparatorChar.ToString(), StringComparison.Ordinal))
                fullRoot += Path.DirectorySeparatorChar;

            using var archive = ZipFile.OpenRead(zipPath);
            foreach (var entry in archive.Entries)
            {
                if (string.IsNullOrEmpty(entry.FullName)) continue;
                var normalizedRelative = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                var destPath = Path.GetFullPath(Path.Combine(fullRoot, normalizedRelative));
                if (!destPath.StartsWith(fullRoot, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("안전하지 않은 압축 경로가 감지되어 업데이트를 중단했습니다.");

                if (entry.FullName.EndsWith("/", StringComparison.Ordinal) || entry.FullName.EndsWith("\\", StringComparison.Ordinal))
                {
                    Directory.CreateDirectory(destPath);
                    continue;
                }
                var parent = Path.GetDirectoryName(destPath);
                if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent!);
                entry.ExtractToFile(destPath, overwrite: true);
            }
        }

        string LocateAndVerifyPayload(string extractDir, AppSemVer expectedMinVersion)
        {
            var nested = Path.Combine(extractDir, "GH-Status");
            var payload = Directory.Exists(nested) ? nested : extractDir;
            var exePath = Path.Combine(payload, "GHStatus.exe");
            var runtimesDir = Path.Combine(payload, "runtimes");
            var uiDir = Path.Combine(payload, "ui");
            var uiIndex = Path.Combine(uiDir, "index.html");

            if (!File.Exists(exePath) || !Directory.Exists(runtimesDir) || !Directory.Exists(uiDir) || !File.Exists(uiIndex))
                throw new InvalidDataException("압축 해제된 업데이트 패키지 구성이 올바르지 않습니다.");

            var info = FileVersionInfo.GetVersionInfo(exePath);
            var rawProduct = (info.ProductVersion ?? "").Split('+')[0].Trim();
            var extractedVer = AppSemVer.Parse(rawProduct)
                ?? new AppSemVer(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart);
            var current = AppSemVer.Parse(CurrentVersion);
            if (!current.HasValue || !(extractedVer > current.Value) || extractedVer < expectedMinVersion)
                throw new InvalidDataException("패키지 버전(" + extractedVer + ")이 현재 버전보다 높지 않아 설치를 중단했습니다.");

            return payload;
        }

        static string PsQuote(string s) => "'" + s.Replace("'", "''") + "'";

        static void LaunchUpdaterScript(string tempRoot, string payloadDir, string targetDir)
        {
            var pid = Process.GetCurrentProcess().Id;
            var scriptPath = Path.Combine(tempRoot, "apply-update.ps1");
            var script = string.Join("\r\n", new[]
            {
                "$ErrorActionPreference = 'Stop'",
                "$targetPid = " + pid,
                "$sourceDir = " + PsQuote(payloadDir),
                "$targetDir = " + PsQuote(targetDir),
                "$tempRoot = " + PsQuote(tempRoot),
                "for ($i = 0; $i -lt 150; $i++) {",
                "  if (-not (Get-Process -Id $targetPid -ErrorAction SilentlyContinue)) { break }",
                "  Start-Sleep -Milliseconds 200",
                "}",
                "Start-Sleep -Milliseconds 400",
                "$copied = $false",
                "for ($attempt = 0; $attempt -lt 6; $attempt++) {",
                "  try {",
                "    Get-ChildItem -LiteralPath $sourceDir -Force | ForEach-Object {",
                "      Copy-Item -LiteralPath $_.FullName -Destination $targetDir -Recurse -Force",
                "    }",
                "    $copied = $true",
                "    break",
                "  } catch {",
                "    Start-Sleep -Milliseconds 500",
                "  }",
                "}",
                "if ($copied) {",
                "  $exe = Join-Path $targetDir 'GHStatus.exe'",
                "  if (Test-Path -LiteralPath $exe) {",
                "    Start-Process -FilePath $exe -WorkingDirectory $targetDir",
                "  }",
                "}",
                "Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue",
            });
            File.WriteAllText(scriptPath, script, new UTF8Encoding(encoderShouldEmitUTF8Identifier: true));

            var ps = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + scriptPath + "\"")
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden,
            };
            Process.Start(ps);
        }
    }
}
