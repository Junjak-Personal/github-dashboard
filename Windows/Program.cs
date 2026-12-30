using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Microsoft.Win32;

namespace GHStatus
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            // --capture 파일 조직 탭: 빌드 검사에서 화면을 그림으로 남기고 끝낸다
            var capture = args.Length == 4 && args[0] == "--capture" ? args : null;
            using var one = new Mutex(true, "GHStatus.dev.junjak", out var first);
            using var show = new EventWaitHandle(false, EventResetMode.AutoReset, "GHStatus.dev.junjak.show");
            if (!first && capture == null) { show.Set(); return; } // 이미 떠 있으면 그 창을 연다
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            var window = new MainWindow(capture, args.Length == 1 && args[0] == "--tray");
            _ = window.Handle; // 창을 열지 않아도 메시지를 받을 수 있게 먼저 만든다
            var wait = ThreadPool.RegisterWaitForSingleObject(show, (_, _) => window.BeginInvoke((Action)window.Open), null, -1, false);
            Application.Run(window);
            wait.Unregister(null);
        }
    }

    sealed class MainWindow : Form
    {
        const string Host = "ghstatus.example"; // 앱 안에서만 쓰는 주소
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

        readonly string[]? capture;
        readonly bool quiet; // 로그인할 때 자동으로 뜨면 창은 열지 않는다
        readonly WebView2 view = new WebView2 { Dock = DockStyle.Fill };
        readonly NotifyIcon tray = new NotifyIcon { Text = "GH Status" };
        readonly ContextMenuStrip menu = new ContextMenuStrip();
        readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 60000 };
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        readonly List<ToolStripItem> requests = new List<ToolStripItem>();
        readonly AppUpdater updater;
        readonly ToolStripMenuItem updateMenuItem;
        bool ready, quitting;

        public MainWindow(string[]? capture, bool quiet)
        {
            this.capture = capture;
            this.quiet = quiet;
            if (quiet) Opacity = 0;
            Text = "GH Status";
            AutoScaleMode = AutoScaleMode.Dpi;
            StartPosition = FormStartPosition.Manual;
            MinimumSize = new Size(360, 420);
            Size = new Size(1180, 820);
            Controls.Add(view);

            updateMenuItem = new ToolStripMenuItem("업데이트 확인", null, (_, _) => TriggerUpdateCheck());
            updater = new AppUpdater(capture != null, state => OnUpdateStateChanged(state));

            var startup = new ToolStripMenuItem("로그인할 때 자동 실행") { Checked = StartsAtLogin() };
            startup.Click += (_, _) => { SetStartsAtLogin(!startup.Checked); startup.Checked = StartsAtLogin(); };
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("창 열기", null, (_, _) => Open());
            menu.Items.Add("지금 갱신", null, (_, _) => Send(new Dictionary<string, object> { ["op"] = "refresh" }));
            menu.Items.Add("설정", null, (_, _) => OpenSettings());
            menu.Items.Add(updateMenuItem);
            menu.Items.Add(startup);
            menu.Items.Add("종료", null, (_, _) => { quitting = true; Close(); });
            tray.ContextMenuStrip = menu;
            tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) Toggle(); };
            Badge(0, new object[0]);
            Icon = (Icon)tray.Icon.Clone();
            tray.Visible = capture == null;
            timer.Tick += (_, _) => Send(new Dictionary<string, object> { ["op"] = "tick" });
        }

        protected override async void OnLoad(EventArgs e)
        {
            base.OnLoad(e);
            var area = Screen.FromPoint(Cursor.Position).WorkingArea;
            Size = new Size(Math.Min(Width, area.Width - 24), Math.Min(Height, area.Height - 24));
            Location = new Point(area.Left + (area.Width - Width) / 2, area.Top + (area.Height - Height) / 2);
            if (capture == null) Recall();
            try
            {
                await Start();
                if (quiet) { Hide(); Opacity = 1; }
            }
            catch (WebView2RuntimeNotFoundException)
            {
                Fail("Microsoft Edge WebView2 런타임이 필요합니다. 설치한 뒤 다시 실행해 주세요.");
            }
            catch (Exception error)
            {
                Fail("화면을 열지 못했습니다: " + error.Message);
            }
        }

        void Fail(string text)
        {
            if (capture == null) MessageBox.Show(text, "GH Status", MessageBoxButtons.OK, MessageBoxIcon.Error);
            else
            {
                try { File.WriteAllText(capture[1] + ".err.txt", text); } catch (IOException) { }
                Console.Error.WriteLine(text);
                Environment.ExitCode = 1;
            }
            quitting = true;
            Close();
        }

        async Task Start()
        {
            var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GHStatus", capture == null ? "WebView2" : "Capture");
            var env = await CoreWebView2Environment.CreateAsync(null, data);
            await view.EnsureCoreWebView2Async(env);
            var core = view.CoreWebView2;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.SetVirtualHostNameToFolderMapping(Host, Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ui"), CoreWebView2HostResourceAccessKind.Deny);
            core.NavigationStarting += (_, e) => { if (!Ours(e.Uri)) e.Cancel = true; };
            core.NewWindowRequested += (_, e) => { e.Handled = true; OpenGitHub(e.Uri); };
            core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
            core.WebMessageReceived += (_, e) => { if (Ours(e.Source)) Receive(e.TryGetWebMessageAsString()); };
            ready = true;
            timer.Start();
            updater.Start();
            core.Navigate("https://" + Host + "/index.html" + (capture == null ? "" : "?org=" + capture[2] + "&kind=" + capture[3]));
        }

        void OnUpdateStateChanged(Dictionary<string, object> state)
        {
            if (IsDisposed || !IsHandleCreated) return;
            void Apply()
            {
                if (IsDisposed) return;
                var st = state.TryGetValue("status", out var s) ? s as string : null;
                var tag = state.TryGetValue("tagName", out var t) ? t as string : null;
                updateMenuItem.Text = st == "available" && !string.IsNullOrEmpty(tag)
                    ? "업데이트 확인 (" + tag + ")"
                    : "업데이트 확인";
                Send(new Dictionary<string, object> { ["op"] = "updateState", ["state"] = state });
            }
            if (InvokeRequired) BeginInvoke((Action)Apply);
            else Apply();
        }

        void OpenSettings(string? section = null)
        {
            Open();
            var msg = new Dictionary<string, object> { ["op"] = "prefs" };
            if (!string.IsNullOrEmpty(section)) msg["section"] = section!;
            Send(msg);
        }

        void TriggerUpdateCheck()
        {
            OpenSettings("update");
            _ = updater.CheckForUpdatesAsync(true);
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            if (keyData == (Keys.Control | Keys.Oemcomma))
            {
                OpenSettings();
                return true;
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        static bool Ours(string text) => Uri.TryCreate(text, UriKind.Absolute, out var uri) && uri.Scheme == "https" && uri.Host == Host;

        /// <summary>github.com 주소만 기본 브라우저로 연다</summary>
        static void OpenGitHub(string text)
        {
            if (Uri.TryCreate(text, UriKind.Absolute, out var uri) && uri.Scheme == "https" && uri.Host == "github.com" && uri.IsDefaultPort)
                Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
        }

        void Send(Dictionary<string, object> message)
        {
            if (ready && !IsDisposed) view.CoreWebView2.PostWebMessageAsJson(json.Serialize(message));
        }

        async void Receive(string text)
        {
            var m = json.Deserialize<Dictionary<string, object>>(text);
            switch (m["op"] as string)
            {
                case "gh":
                    m.TryGetValue("input", out var input);
                    var reply = await Gh.Run((string)m["path"], input as string);
                    reply["op"] = "gh";
                    reply["id"] = m["id"];
                    Send(reply);
                    break;
                case "orgs":
                    var orgs = await Gh.Orgs();
                    orgs["op"] = "gh";
                    orgs["id"] = m["id"];
                    Send(orgs);
                    break;
                case "probeServices":
                    var rawUrls = (m.TryGetValue("urls", out var urlsObj) ? urlsObj as System.Collections.ArrayList : null)
                        ?.OfType<string>() ?? Enumerable.Empty<string>();
                    var results = await ServiceProbe.ProbeManyAsync(rawUrls, capture != null);
                    Send(new Dictionary<string, object> { ["op"] = "services", ["id"] = m["id"], ["results"] = results });
                    break;
                case "openService":
                    if (m.TryGetValue("url", out var svcUrl)) ServiceProbe.Open(svcUrl as string);
                    break;
                case "review":
                    var mode = m.TryGetValue("mode", out var rawMode) ? rawMode as string ?? "team" : "team";
                    var team = m.TryGetValue("team", out var rawTeam) ? rawTeam as string ?? "" : "";
                    var must = m.TryGetValue("must", out var rawMust) && rawMust is bool bMust && bMust;
                    var workflow = m.TryGetValue("workflow", out var rawWf) ? rawWf as string ?? "" : "";
                    var gitRef = m.TryGetValue("ref", out var rawRef) ? rawRef as string ?? "main" : "main";
                    var commentBody = m.TryGetValue("commentBody", out var rawBody) ? rawBody as string ?? "" : "";
                    var inputDict = new Dictionary<string, string>();
                    if (m.TryGetValue("inputs", out var rawInputs) && rawInputs is Dictionary<string, object> dict)
                    {
                        foreach (var kv in dict)
                        {
                            if (kv.Value != null) inputDict[kv.Key] = kv.Value.ToString() ?? "";
                        }
                    }
                    var asked = await Gh.Review(mode, (string)m["repo"], (int)m["num"], team, must, workflow, gitRef, inputDict, commentBody);
                    asked["op"] = "gh";
                    asked["id"] = m["id"];
                    Send(asked);
                    break;
                case "tray":
                    var list = m["items"] as System.Collections.ArrayList;
                    Badge((int)m["count"], list?.ToArray() ?? new object[0], m["what"] as string ?? "리뷰 요청", (bool)m["show"]);
                    break;
                case "clearWidget":
                    Badge(0, new object[0]);
                    break;
                case "notify":
                    if (tray.Visible && m["text"] is string news && news.Length > 0) tray.ShowBalloonTip(5000, "GH Status", news, ToolTipIcon.None);
                    break;
                case "pin":
                    TopMost = (bool)m["on"];
                    break;
                case "getUpdateState":
                    updater.PublishState();
                    break;
                case "checkUpdate":
                    var manual = !m.TryGetValue("manual", out var rawManual) || !(rawManual is bool bm) || bm;
                    _ = updater.CheckForUpdatesAsync(manual);
                    break;
                case "installUpdate":
                    _ = updater.InstallUpdateAsync(() =>
                    {
                        if (IsDisposed || !IsHandleCreated) return;
                        BeginInvoke((Action)(() =>
                        {
                            quitting = true;
                            Close();
                        }));
                    });
                    break;
                case "openReleaseUrl":
                    updater.OpenReleasePage(m.TryGetValue("url", out var rawRelUrl) ? rawRelUrl as string : null);
                    break;
                case "loaded" when capture != null:
                    await SavePicture();
                    break;
            }
        }

        async Task SavePicture()
        {
            await Task.Delay(1500);
            using (var file = File.Create(capture![1]))
                await view.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, file);
            // 화면 글자와, 가로로 넘친 폭을 함께 남겨 검사가 읽게 한다
            var text = await view.CoreWebView2.ExecuteScriptAsync("document.documentElement.scrollWidth - innerWidth + '\\n' + document.body.innerText");
            File.WriteAllText(capture[1] + ".txt", json.Deserialize<string>(text));
            quitting = true;
            Close();
        }

        // 창: 닫으면 트레이로 숨는다

        public void Open()
        {
            Show();
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
            Activate();
        }

        // 옮긴 자리와 크기를 기억한다
        static string Place => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GHStatus", "window.txt");

        void Recall()
        {
            try
            {
                if (File.Exists(Place) && new RectangleConverter().ConvertFromInvariantString(File.ReadAllText(Place)) is Rectangle old
                    && Screen.AllScreens.Any(s => s.WorkingArea.IntersectsWith(old))) Bounds = old;
            }
            catch (Exception e) when (e is IOException || e is ArgumentException || e is NotSupportedException || e is UnauthorizedAccessException) { }
        }

        void Remember()
        {
            if (capture != null || WindowState != FormWindowState.Normal) return;
            try { File.WriteAllText(Place, new RectangleConverter().ConvertToInvariantString(Bounds)); }
            catch (Exception e) when (e is IOException || e is UnauthorizedAccessException) { }
        }

        void Toggle()
        {
            if (Visible && WindowState != FormWindowState.Minimized) Hide(); else Open();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            Remember();
            if (!quitting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); return; }
            updater.Stop();
            tray.Visible = false;
            base.OnFormClosing(e);
        }

        // 트레이

        void Badge(int count, object[] items, string what = "리뷰 요청", bool show = true)
        {
            var line = count == 0 ? what + " 없음" : what + " " + count + "건";
            tray.Text = "GH Status: " + line;
            foreach (var old in requests) { menu.Items.Remove(old); old.Dispose(); }
            requests.Clear();
            requests.Add(new ToolStripMenuItem(line) { Enabled = false });
            foreach (var item in items)
            {
                if (!(item is Dictionary<string, object> pr)) continue;
                var url = pr["url"] as string ?? "";
                requests.Add(new ToolStripMenuItem((pr["text"] as string ?? "").Replace("&", "&&"), null, (_, _) => OpenGitHub(url)));
            }
            for (var i = 0; i < requests.Count; i++) menu.Items.Insert(i, requests[i]);

            var size = SystemInformation.SmallIconSize.Width * 2;
            using var picture = new Bitmap(size, size);
            using (var g = Graphics.FromImage(picture))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                using var ground = new SolidBrush(count == 0 || !show ? Color.FromArgb(77, 88, 97) : Color.FromArgb(201, 28, 18));
                g.FillEllipse(ground, 0, 0, size - 1, size - 1);
                var text = !show ? "•" : count > 99 ? "99" : count.ToString();
                using var font = new Font("Segoe UI", size * (text.Length > 1 ? 0.52f : 0.66f), FontStyle.Bold, GraphicsUnit.Pixel);
                using var center = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
                g.DrawString(text, font, Brushes.White, new RectangleF(0, 0, size, size), center);
            }
            var handle = picture.GetHicon();
            var before = tray.Icon;
            using (var made = Icon.FromHandle(handle)) tray.Icon = (Icon)made.Clone();
            DestroyIcon(handle);
            before?.Dispose();
        }

        [DllImport("user32.dll")]
        static extern bool DestroyIcon(IntPtr handle);

        static string Startup => "\"" + Application.ExecutablePath + "\" --tray";

        static bool StartsAtLogin()
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue("GHStatus") as string == Startup;
        }

        static void SetStartsAtLogin(bool on)
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (on) key.SetValue("GHStatus", Startup);
            else key.DeleteValue("GHStatus", false);
        }
    }
}
