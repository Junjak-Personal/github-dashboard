using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace GHStatus
{
    /// <summary>이 PC에 로그인된 gh를 실행한다. 정해 둔 조회와 AI 리뷰 재요청만 받는다.</summary>
    static class Gh
    {
        static readonly Regex Runs = new Regex(@"\Arepos/[\w.-]+/[\w.-]+/actions/(runs(/[0-9]+/jobs)?|workflows(/([0-9]+|[A-Za-z0-9._-]+\.ya?ml)/runs)?)\?per_page=[0-9]+\z");
        static readonly Regex Repo = new Regex(@"\A[\w.-]+/[\w.-]+\z");
        static readonly Regex Query = new Regex(@"\A\{""query"":""query[({]");
        static readonly Regex TeamSlug = new Regex(@"\A[a-z0-9][a-z0-9-]{0,63}\z");
        static readonly Regex WorkflowFile = new Regex(@"\A[A-Za-z0-9._-]+\.ya?ml\z");
        static readonly Regex SafeRef = new Regex(@"\A[^\s\x00-\x1f\x7f""\\]{1,255}\z");
        static readonly Regex Digits = new Regex(@"\A[0-9]{1,10}\z");
        static readonly Regex CommentCmd = new Regex(@"\A[/@][^\x00-\x1f\x7f]{0,79}\z");

        static string? Find()
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var places = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';').ToList();
            places.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "GitHub CLI"));
            places.Add(Path.Combine(home, @"Microsoft\WinGet\Links"));
            places.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @"scoop\shims"));
            foreach (var place in places)
            {
                try
                {
                    var path = Path.Combine(place.Trim().Trim('"'), "gh.exe");
                    if (Path.IsPathRooted(path) && File.Exists(path)) return path;
                }
                catch (ArgumentException) { } // PATH에 잘못된 값이 있으면 건너뛴다
            }
            return null;
        }

        /// <summary>AI 리뷰 재요청: 팀 리뷰어 재지정(team), workflow_dispatch(dispatch), PR 댓글 명령(comment)을 지원한다.</summary>
        public static async Task<Dictionary<string, object>> Review(
            string mode,
            string repo,
            int number,
            string team,
            bool assigned,
            string workflow,
            string gitRef,
            Dictionary<string, string>? inputs,
            string commentBody)
        {
            if (repo.Contains("..") || !Repo.IsMatch(repo) || number < 1) return Reply(1, "", "허용하지 않은 요청입니다");
            var normalizedMode = string.IsNullOrEmpty(mode) ? "team" : mode;
            if (normalizedMode == "team")
            {
                if (!TeamSlug.IsMatch(team)) return Reply(1, "", "허용하지 않은 팀 이름입니다");
                var rest = "repos/" + repo + "/pulls/" + number + "/requested_reviewers -f team_reviewers[]=" + team + " --jq .number";
                var removed = await Start("api -X DELETE " + rest, null);
                // 이미 지정돼 있는데 빼지 못했으면, 다시 지정해도 리뷰가 돌지 않는다
                if (assigned && (int)removed["code"] != 0) return removed;
                await Task.Delay(1500);
                return await Start("api -X POST " + rest, null);
            }
            if (normalizedMode == "dispatch")
            {
                if (workflow.Contains("..") || !WorkflowFile.IsMatch(workflow)) return Reply(1, "", "허용하지 않은 워크플로 파일명입니다");
                var trimmedRef = string.IsNullOrEmpty(gitRef) ? "main" : gitRef;
                if (trimmedRef.StartsWith("-", StringComparison.Ordinal) || trimmedRef.Contains("..") || !SafeRef.IsMatch(trimmedRef))
                    return Reply(1, "", "허용하지 않은 브랜치 이름입니다");
                var cleanInputs = new Dictionary<string, string>();
                if (inputs != null)
                {
                    if (inputs.TryGetValue("pr_number", out var prNum) && Digits.IsMatch(prNum))
                        cleanInputs["pr_number"] = prNum;
                    if (inputs.TryGetValue("mode", out var runMode) && (runMode == "full" || runMode == "diff"))
                        cleanInputs["mode"] = runMode;
                    if (inputs.TryGetValue("reviewer", out var reviewer) && (reviewer == "codex" || reviewer == "claude"))
                        cleanInputs["reviewer"] = reviewer;
                }
                var serializer = new JavaScriptSerializer();
                var payload = serializer.Serialize(new Dictionary<string, object> { ["ref"] = trimmedRef, ["inputs"] = cleanInputs });
                return await Start("api -X POST \"repos/" + repo + "/actions/workflows/" + workflow + "/dispatches\" --input -", payload);
            }
            if (normalizedMode == "comment")
            {
                if (commentBody.Contains("\n") || commentBody.Contains("\r") || !CommentCmd.IsMatch(commentBody))
                    return Reply(1, "", "허용하지 않은 댓글 명령입니다");
                var serializer = new JavaScriptSerializer();
                var payload = serializer.Serialize(new Dictionary<string, object> { ["body"] = commentBody });
                return await Start("api -X POST \"repos/" + repo + "/issues/" + number + "/comments\" --input - --jq .id", payload);
            }
            return Reply(1, "", "허용하지 않은 요청입니다");
        }

        public static async Task<Dictionary<string, object>> Run(string path, string? input)
        {
            var graphql = path == "graphql" && input != null && Query.IsMatch(input);
            if (!graphql && (path.Contains("..") || !Runs.IsMatch(path))) return Reply(1, "", "허용하지 않은 요청입니다");
            return await Start(graphql ? "api graphql --input -" : "api \"" + path + "\"", graphql ? input : null);
        }

        /// <summary>앱 업데이트 확인용: 기존 gh 로그인 인증으로 고정된 저장소의 최신 릴리스 JSON만 읽는다.</summary>
        public static Task<Dictionary<string, object>> LatestRelease() =>
            Start("api \"repos/" + AppUpdater.Repo + "/releases/latest\"", null);

        /// <summary>로그인된 gh 계정의 개인 계정과 소속 조직 목록을 조회한다(페이지네이션 포함).</summary>
        public static async Task<Dictionary<string, object>> Orgs()
        {
            var serializer = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var items = new List<Dictionary<string, string>>();
            Dictionary<string, string>? personal = null;

            var me = await Start("api user", null);
            if ((int)me["code"] != 0) return me;
            try
            {
                if (serializer.DeserializeObject((string)me["stdout"]) is Dictionary<string, object> userObj)
                {
                    var login = userObj.TryGetValue("login", out var rawUser) ? rawUser as string : null;
                    if (!string.IsNullOrWhiteSpace(login))
                    {
                        var name = userObj.TryGetValue("name", out var rawName) ? rawName as string : null;
                        personal = new Dictionary<string, string> { ["login"] = login!, ["description"] = name ?? "", ["type"] = "user" };
                        seen.Add(login!);
                    }
                }
            }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }

            for (var page = 1; page <= 20; page++)
            {
                var reply = await Start("api \"user/orgs?per_page=100&page=" + page + "\"", null);
                if ((int)reply["code"] != 0) return reply;
                object? parsed;
                try { parsed = serializer.DeserializeObject((string)reply["stdout"]); }
                catch (ArgumentException) { return Reply(1, "", "조직 목록 응답 형식이 올바르지 않습니다"); }
                catch (InvalidOperationException) { return Reply(1, "", "조직 목록 응답 형식이 올바르지 않습니다"); }
                var list = parsed as object[] ?? (parsed as ArrayList)?.ToArray();
                if (list == null) return Reply(1, "", "조직 목록 응답 형식이 올바르지 않습니다");
                foreach (var entry in list)
                {
                    if (!(entry is Dictionary<string, object> obj)) continue;
                    var login = obj.TryGetValue("login", out var rawLogin) ? rawLogin as string : null;
                    if (string.IsNullOrWhiteSpace(login) || !seen.Add(login!)) continue;
                    var desc = obj.TryGetValue("description", out var rawDesc) ? rawDesc as string : null;
                    items.Add(new Dictionary<string, string> { ["login"] = login!, ["description"] = desc ?? "", ["type"] = "org" });
                }
                if (list.Length < 100) break;
            }
            items.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a["login"], b["login"]));
            if (personal != null) items.Insert(0, personal);
            return Reply(0, serializer.Serialize(items), "");
        }

        static async Task<Dictionary<string, object>> Start(string arguments, string? input)
        {
            var gh = Find();
            if (gh == null) return Reply(127, "", "gh를 찾지 못했습니다");

            var info = new ProcessStartInfo(gh, arguments)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8,
            };
            info.EnvironmentVariables["GH_PROMPT_DISABLED"] = "1";
            try
            {
                using var task = Process.Start(info)!;
                var output = task.StandardOutput.ReadToEndAsync();
                var error = task.StandardError.ReadToEndAsync();
                if (input != null)
                {
                    var bytes = new UTF8Encoding(false).GetBytes(input);
                    await task.StandardInput.BaseStream.WriteAsync(bytes, 0, bytes.Length);
                }
                task.StandardInput.BaseStream.Close();
                var all = Task.WhenAll(output, error);
                if (await Task.WhenAny(all, Task.Delay(60000)) != all)
                {
                    task.Kill();
                    return Reply(1, "", "60초 안에 응답이 없습니다");
                }
                task.WaitForExit();
                return Reply(task.ExitCode, output.Result, error.Result);
            }
            catch (Exception e) when (e is IOException || e is InvalidOperationException || e is System.ComponentModel.Win32Exception)
            {
                return Reply(1, "", e.Message);
            }
        }

        static Dictionary<string, object> Reply(int code, string stdout, string stderr) =>
            new Dictionary<string, object> { ["code"] = code, ["stdout"] = stdout, ["stderr"] = stderr };
    }
}
