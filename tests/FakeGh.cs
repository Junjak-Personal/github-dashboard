// 윈도우 앱의 화면 검사용 가짜 gh. FAKE_GH_DATA 폴더에 있는 지어낸 응답을 돌려준다.
using System;
using System.IO;
using System.Text;

static class FakeGh
{
    static int Main(string[] args)
    {
        string path = args[1], name;
        if (string.Equals(path, "user", StringComparison.Ordinal))
        {
            name = "user";
        }
        else if (path.StartsWith("user/orgs", StringComparison.Ordinal))
        {
            if (path.Contains("page=") && !path.EndsWith("page=1", StringComparison.Ordinal) && !path.Contains("page=1&"))
            {
                Console.Write("[]");
                return 0;
            }
            name = "orgs";
        }
        else
        {
            name = path.Contains("/jobs") ? "jobs" : path.Contains("workflows?") ? "flows" : "runs";
            if (path == "graphql")
            {
                string body = new StreamReader(Console.OpenStandardInput(), Encoding.UTF8).ReadToEnd();
                name = body.Contains("milestones(first") ? "miles" : body.Contains("milestone{url}") ? "mine" : body.Contains("projectsV2(") ? "projects" : body.Contains("ProjectV2{") ? "board"
                    : body.Contains("nodes(ids:") ? "codex" : (body.Contains("repositoryOwner(") || body.Contains("organization(")) ? "repos"
                    : body.Contains("is:issue") ? "issues" : body.Contains("search(") ? "prs" : "viewer";
            }
        }
        byte[] data = File.ReadAllBytes(Path.Combine(Environment.GetEnvironmentVariable("FAKE_GH_DATA"), name + ".json"));
        using (Stream output = Console.OpenStandardOutput()) output.Write(data, 0, data.Length);
        return 0;
    }
}
