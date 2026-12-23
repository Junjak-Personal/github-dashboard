using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

namespace GHStatus
{
    /// <summary>이 PC에 로그인된 gh를 실행한다. 정해 둔 조회 두 가지만 받는다.</summary>
    static class Gh
    {
        static readonly Regex Runs = new Regex(@"\Arepos/[\w.-]+/[\w.-]+/actions/runs(/[0-9]+/jobs)?\?per_page=[0-9]+\z");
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

        public static async Task<Dictionary<string, object>> Run(string path, string? input)
        {
            var graphql = path == "graphql" && input != null && Query.IsMatch(input);
            if (!graphql && !Runs.IsMatch(path)) return Reply(1, "", "허용하지 않은 요청입니다");
            var gh = Find();
            if (gh == null) return Reply(127, "", "gh를 찾지 못했습니다");

            var info = new ProcessStartInfo(gh, graphql ? "api graphql --input -" : "api \"" + path + "\"")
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
                if (graphql)
                {
                    var bytes = new UTF8Encoding(false).GetBytes(input!);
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
