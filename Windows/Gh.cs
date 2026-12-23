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
    /// <summary>이 PC에 로그인된 gh를 실행한다. 정해 둔 조회와 Codex 재리뷰 요청만 받는다.</summary>
    static class Gh
    {
        static readonly Regex Runs = new Regex(@"\Arepos/[\w.-]+/[\w.-]+/actions/(runs(/[0-9]+/jobs)?|workflows(/([0-9]+|codex-review\.yml)/runs)?)\?per_page=[0-9]+\z");
        static readonly Regex Repo = new Regex(@"\A[\w.-]+/[\w.-]+\z");
        static readonly Regex Query = new Regex(@"\A\{""query"":""query[({]");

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

        /// <summary>Codex 리뷰 팀을 리뷰어에서 뺐다가 다시 지정한다. 다시 지정될 때 리뷰가 돈다.</summary>
        public static async Task<Dictionary<string, object>> Review(string repo, int number, string team, bool assigned)
        {
            if (!Repo.IsMatch(repo) || number < 1 || (team != "codex-review" && team != "codex-diff-review")) return Reply(1, "", "허용하지 않은 요청입니다");
            var rest = "repos/" + repo + "/pulls/" + number + "/requested_reviewers -f team_reviewers[]=" + team + " --jq .number";
            var removed = await Start("api -X DELETE " + rest, null);
            // 이미 지정돼 있는데 빼지 못했으면, 다시 지정해도 리뷰가 돌지 않는다
            if (assigned && (int)removed["code"] != 0) return removed;
            await Task.Delay(1500);
            return await Start("api -X POST " + rest, null);
        }

        public static async Task<Dictionary<string, object>> Run(string path, string? input)
        {
            var graphql = path == "graphql" && input != null && Query.IsMatch(input);
            if (!graphql && !Runs.IsMatch(path)) return Reply(1, "", "허용하지 않은 요청입니다");
            return await Start(graphql ? "api graphql --input -" : "api \"" + path + "\"", graphql ? input : null);
        }

        /// <summary>로그인된 gh 계정의 소속 조직 목록을 조회한다(페이지네이션 포함).</summary>
        public static async Task<Dictionary<string, object>> Orgs()
        {
            var serializer = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var items = new List<Dictionary<string, string>>();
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
                    items.Add(new Dictionary<string, string> { ["login"] = login!, ["description"] = desc ?? "" });
                }
                if (list.Length < 100) break;
            }
            items.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a["login"], b["login"]));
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
