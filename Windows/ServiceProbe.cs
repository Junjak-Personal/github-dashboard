using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace GHStatus
{
    /// <summary>Windows 네이티브 HTTP 헬스 체크. WebView2의 CORS/CSP 제약을 우회해 상태 코드와 응답 시간을 측정한다.</summary>
    static class ServiceProbe
    {
        const int SlowThresholdMs = 2000;
        const int MaxBodyBytes = 8192;
        const int MaxEndpoints = 50;

        static readonly HttpClient Client = CreateClient();

        static HttpClient CreateClient()
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            var handler = new HttpClientHandler
            {
                UseCookies = false,
                AllowAutoRedirect = true,
                AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate,
            };
            var client = new HttpClient(handler)
            {
                Timeout = TimeSpan.FromSeconds(10),
            };
            client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "application/json, text/html;q=0.9, */*;q=0.8");
            client.DefaultRequestHeaders.TryAddWithoutValidation("Cache-Control", "no-cache");
            client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "GH-Status/1.0");
            return client;
        }

        public static Uri? ValidUri(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var trimmed = raw!.Trim();
            if (trimmed.Length == 0 || trimmed.Length > 2048) return null;
            foreach (var ch in trimmed)
                if (ch < 0x21 || ch == 0x7F) return null;
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return null;
            if (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps) return null;
            if (string.IsNullOrEmpty(uri.Host) || !string.IsNullOrEmpty(uri.UserInfo)) return null;
            return uri;
        }

        public static void Open(string? raw)
        {
            var uri = ValidUri(raw);
            if (uri != null)
                Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
        }

        public static async Task<List<Dictionary<string, object>>> ProbeManyAsync(IEnumerable<string> rawUrls, bool isCapture)
        {
            var urls = rawUrls.Take(MaxEndpoints).ToList();
            if (isCapture)
            {
                var mocked = CaptureMock(urls);
                if (mocked != null) return mocked;
            }
            using var gate = new SemaphoreSlim(6);
            var tasks = urls.Select(async raw =>
            {
                await gate.WaitAsync().ConfigureAwait(false);
                try { return await ProbeAsync(raw).ConfigureAwait(false); }
                finally { gate.Release(); }
            });
            var results = await Task.WhenAll(tasks).ConfigureAwait(false);
            return results.ToList();
        }

        static async Task<Dictionary<string, object>> ProbeAsync(string raw)
        {
            var trimmed = (raw ?? "").Trim();
            var checkedAt = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ");
            var uri = ValidUri(trimmed);
            if (uri == null)
                return Result(trimmed, "down", null, 0, "올바르지 않은 URL", checkedAt);

            var sw = Stopwatch.StartNew();
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, uri);
                using var res = await Client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
                var code = (int)res.StatusCode;
                var contentType = res.Content?.Headers?.ContentType?.MediaType ?? "";
                string? actuator = null;
                if (ShouldInspectBody(uri, contentType) && res.Content != null)
                {
                    using var stream = await res.Content.ReadAsStreamAsync().ConfigureAwait(false);
                    var bytes = await ReadBoundedAsync(stream, MaxBodyBytes).ConfigureAwait(false);
                    actuator = ParseActuatorStatus(bytes);
                }
                sw.Stop();
                var ms = (int)Math.Max(0, sw.ElapsedMilliseconds);
                var (status, detail) = Evaluate(code, actuator, ms, null);
                return Result(trimmed, status, code, ms, detail, DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ"));
            }
            catch (TaskCanceledException)
            {
                sw.Stop();
                return Result(trimmed, "down", null, (int)Math.Max(0, sw.ElapsedMilliseconds), "시간 초과", DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ"));
            }
            catch (HttpRequestException ex)
            {
                sw.Stop();
                return Result(trimmed, "down", null, (int)Math.Max(0, sw.ElapsedMilliseconds), Describe(ex), DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ"));
            }
            catch (Exception)
            {
                sw.Stop();
                return Result(trimmed, "down", null, (int)Math.Max(0, sw.ElapsedMilliseconds), "연결 실패", DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ"));
            }
        }

        static bool ShouldInspectBody(Uri uri, string contentType) =>
            contentType.IndexOf("json", StringComparison.OrdinalIgnoreCase) >= 0
            || uri.AbsolutePath.IndexOf("health", StringComparison.OrdinalIgnoreCase) >= 0;

        static async Task<byte[]> ReadBoundedAsync(Stream stream, int maxBytes)
        {
            using var ms = new MemoryStream();
            var buf = new byte[1024];
            var total = 0;
            while (total < maxBytes)
            {
                var read = await stream.ReadAsync(buf, 0, Math.Min(buf.Length, maxBytes - total)).ConfigureAwait(false);
                if (read <= 0) break;
                ms.Write(buf, 0, read);
                total += read;
            }
            return ms.ToArray();
        }

        static string? ParseActuatorStatus(byte[] bytes)
        {
            if (bytes.Length == 0) return null;
            try
            {
                var text = Encoding.UTF8.GetString(bytes);
                var obj = new JavaScriptSerializer().DeserializeObject(text) as Dictionary<string, object>;
                if (obj != null && obj.TryGetValue("status", out var val) && val is string s)
                {
                    var cleaned = s.Trim().ToUpperInvariant();
                    return cleaned.Length > 0 ? cleaned : null;
                }
            }
            catch (Exception) { }
            return null;
        }

        static (string Status, string? Detail) Evaluate(int? httpStatus, string? actuator, int latencyMs, string? error)
        {
            if (!string.IsNullOrEmpty(error)) return ("down", error);
            if (!httpStatus.HasValue) return ("down", "응답 없음");
            var code = httpStatus.Value;
            var slow = latencyMs >= SlowThresholdMs;
            if (!string.IsNullOrEmpty(actuator))
            {
                if (actuator == "UP" && code >= 200 && code < 300)
                    return (slow ? "degraded" : "up", "UP");
                if (actuator == "DOWN" || actuator == "OUT_OF_SERVICE" || code >= 400 || code < 200)
                    return ("down", actuator);
                return ("degraded", actuator);
            }
            if (code >= 200 && code < 400)
                return (slow ? "degraded" : "up", null);
            return ("down", null);
        }

        static string Describe(HttpRequestException ex)
        {
            if (ex.InnerException is WebException web)
            {
                switch (web.Status)
                {
                    case WebExceptionStatus.Timeout: return "시간 초과";
                    case WebExceptionStatus.NameResolutionFailure: return "DNS 오류";
                    case WebExceptionStatus.ConnectFailure: return "연결 거부";
                    case WebExceptionStatus.TrustFailure:
                    case WebExceptionStatus.SecureChannelFailure: return "TLS 오류";
                }
            }
            return "연결 실패";
        }

        static Dictionary<string, object> Result(string url, string status, int? httpStatus, int latencyMs, string? detail, string checkedAt)
        {
            var dict = new Dictionary<string, object>
            {
                ["url"] = url,
                ["status"] = status,
                ["latencyMs"] = latencyMs,
                ["checkedAt"] = checkedAt,
            };
            if (httpStatus.HasValue) dict["httpStatus"] = httpStatus.Value;
            if (!string.IsNullOrEmpty(detail)) dict["detail"] = detail!;
            return dict;
        }

        static List<Dictionary<string, object>>? CaptureMock(List<string> urls)
        {
            var dir = Environment.GetEnvironmentVariable("FAKE_GH_DATA");
            if (string.IsNullOrEmpty(dir)) return null;
            var path = Path.Combine(dir, "services.json");
            if (!File.Exists(path)) return null;
            try
            {
                var raw = new JavaScriptSerializer().DeserializeObject(File.ReadAllText(path, Encoding.UTF8));
                var items = raw as object[] ?? (raw as ArrayList)?.ToArray();
                if (items == null) return null;
                var byUrl = new Dictionary<string, Dictionary<string, object>>(StringComparer.Ordinal);
                foreach (var item in items)
                {
                    if (item is Dictionary<string, object> d && d.TryGetValue("url", out var u) && u is string s)
                        byUrl[s] = d;
                }
                var now = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ");
                var list = new List<Dictionary<string, object>>();
                foreach (var u in urls)
                {
                    if (byUrl.TryGetValue(u, out var hit))
                    {
                        var copy = new Dictionary<string, object>(hit) { ["checkedAt"] = now };
                        list.Add(copy);
                    }
                    else
                    {
                        list.Add(Result(u, "up", 200, 95, null, now));
                    }
                }
                return list;
            }
            catch (Exception)
            {
                return null;
            }
        }
    }
}
