using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace WinHealthAudit.Window
{
    internal static class Launcher
    {
        private static bool _smoke;
        private static bool _loaded;
        private static int _port = 8777;
        private static string _webviewDir;
        private static Process _serverProc;

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int MessageBox(IntPtr handle, string text, string caption, uint type);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetDllDirectory(string lpPathName);

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);

        [DllImport("shcore.dll")]
        private static extern int SetProcessDpiAwareness(int awareness);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        private static void EnableDpiAwareness()
        {
            try
            {
                // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
                if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return;
            }
            catch { }
            try
            {
                // PROCESS_PER_MONITOR_DPI_AWARE = 2
                if (SetProcessDpiAwareness(2) == 0) return;
            }
            catch { }
            try { SetProcessDPIAware(); } catch { }
        }

        [STAThread]
        private static int Main(string[] args)
        {
            _smoke = args.Length == 1 && args[0] == "--smoke";
            EnableDpiAwareness();
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            try
            {
                Run();
                return _loaded ? 0 : 1;
            }
            catch (Exception ex)
            {
                if (!_smoke) MessageBox(IntPtr.Zero, ex.Message, "WinHealthAudit", 0x10);
                return 1;
            }
        }

        private static void Run()
        {
            var dir = AppDomain.CurrentDomain.BaseDirectory;
            var exePath = Assembly.GetEntryAssembly().Location;

            var appRoot = Path.Combine(
                _smoke ? Environment.CurrentDirectory : Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "WinHealthAudit");
            if (_smoke && Directory.Exists(appRoot)) throw new IOException("Tests require an empty working directory.");
            var dataDir = Path.Combine(appRoot, "gui");
            _webviewDir = Path.Combine(appRoot, "webview2");
            Directory.CreateDirectory(dataDir);
            Directory.CreateDirectory(_webviewDir);

            ExtractGuiBundle(dataDir);
            Extract(_webviewDir, "Microsoft.Web.WebView2.Core.dll", false);
            Extract(_webviewDir, "Microsoft.Web.WebView2.WinForms.dll", false);
            Extract(_webviewDir, "WebView2Loader.dll", false);
            SetDllDirectory(_webviewDir);

            AppDomain.CurrentDomain.AssemblyResolve += (sender, args) =>
            {
                var shortName = new AssemblyName(args.Name).Name + ".dll";
                var candidate = Path.Combine(_webviewDir, shortName);
                return File.Exists(candidate) ? Assembly.LoadFrom(candidate) : null;
            };

            var script = Path.Combine(dataDir, "app.ps1");
            if (!File.Exists(script))
            {
                script = Extract(dataDir, "app.ps1", true);
                Extract(dataDir, "index.html", true);
                Extract(dataDir, "logo.png", true);
                Extract(dataDir, "logo.ico", false);
            }

            var engine = ExtractEngine(appRoot) ?? FindEngine(dir);

            if (!IsPortFree(_port))
            {
                _port = FindFreePort();
            }
            StartServer(script, engine, exePath, _port);
            try
            {
                WaitForServer(_port);
                OpenStandaloneWindow(appRoot);
            }
            finally
            {
                using (_serverProc)
                {
                    if (_serverProc != null && !_serverProc.HasExited) _serverProc.Kill();
                }
            }
        }

        private static bool _isFullscreen;
        private static FormBorderStyle _prevBorder = FormBorderStyle.Sizable;
        private static FormWindowState _prevState = FormWindowState.Normal;
        private static Rectangle _prevBounds;

        private static void ToggleFullscreen(Form form)
        {
            if (form == null || form.IsDisposed) return;
            if (!_isFullscreen)
            {
                _prevBorder = form.FormBorderStyle;
                _prevState = form.WindowState;
                _prevBounds = form.Bounds;
                form.WindowState = FormWindowState.Normal;
                form.FormBorderStyle = FormBorderStyle.None;
                form.Bounds = Screen.FromControl(form).Bounds;
                _isFullscreen = true;
            }
            else
            {
                form.FormBorderStyle = _prevBorder;
                form.WindowState = FormWindowState.Normal;
                if (_prevBounds.Width > 0 && _prevBounds.Height > 0)
                    form.Bounds = _prevBounds;
                if (_prevState == FormWindowState.Maximized)
                    form.WindowState = FormWindowState.Maximized;
                _isFullscreen = false;
            }
        }

        private static void OpenStandaloneWindow(string appRoot)
        {
            var url = "http://127.0.0.1:" + _port + "/";
            var wa = Screen.PrimaryScreen != null ? Screen.PrimaryScreen.WorkingArea : new Rectangle(0, 0, 1380, 860);
            var initW = Math.Min(1380, Math.Max(760, wa.Width - 40));
            var initH = Math.Min(860, Math.Max(560, wa.Height - 40));
            var minW = Math.Min(920, Math.Max(640, wa.Width - 40));
            var minH = Math.Min(640, Math.Max(480, wa.Height - 40));

            var form = new Form
            {
                Text = "WinHealthAudit \\\\ ESLL",
                Width = initW,
                Height = initH,
                MinimumSize = new Size(minW, minH),
                StartPosition = FormStartPosition.CenterScreen,
                BackColor = Color.Black,
                ForeColor = Color.White,
                KeyPreview = true
            };

            form.KeyDown += (s, e) =>
            {
                if (e.KeyCode == Keys.F11)
                {
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                    ToggleFullscreen(form);
                }
            };

            try
            {
                using (var s = Assembly.GetEntryAssembly().GetManifestResourceStream("logo.ico"))
                {
                    if (s != null) form.Icon = new Icon(s);
                }
            }
            catch { }

            form.HandleCreated += (s, e) =>
            {
                try
                {
                    int dark = 1;
                    DwmSetWindowAttribute(form.Handle, 20, ref dark, sizeof(int));
                }
                catch { }
            };

            var webView = new WebView2
            {
                Dock = DockStyle.Fill,
                DefaultBackgroundColor = Color.Black
            };
            form.Controls.Add(webView);
            if (_smoke)
            {
                form.Opacity = 0;
                form.ShowInTaskbar = false;
                var timeout = new System.Windows.Forms.Timer { Interval = 45000 };
                timeout.Tick += (s, e) => form.Close();
                form.FormClosed += (s, e) => timeout.Dispose();
                timeout.Start();
            }

            form.Load += async (s, e) =>
            {
                try
                {
                    var userData = Path.Combine(appRoot, "ebwebview");
                    var env = await CoreWebView2Environment.CreateAsync(null, userData);
                    await webView.EnsureCoreWebView2Async(env);
                    webView.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
                    webView.CoreWebView2.Settings.AreBrowserAcceleratorKeysEnabled = false;
                    webView.CoreWebView2.Settings.IsStatusBarEnabled = false;
                    webView.CoreWebView2.Settings.IsZoomControlEnabled = false;
                    webView.KeyDown += (ks, ke) =>
                    {
                        if (ke.KeyCode == Keys.F11)
                        {
                            ke.Handled = true;
                            ke.SuppressKeyPress = true;
                            ToggleFullscreen(form);
                        }
                    };
                    webView.CoreWebView2.WebMessageReceived += (ws, we) =>
                    {
                        try
                        {
                            if (we.TryGetWebMessageAsString() == "toggle-fullscreen")
                                form.BeginInvoke((Action)(() => ToggleFullscreen(form)));
                        }
                        catch { }
                    };
                    webView.CoreWebView2.NavigationStarting += (sender, args) =>
                        args.Cancel = !args.Uri.StartsWith(url, StringComparison.OrdinalIgnoreCase);
                    webView.CoreWebView2.NewWindowRequested += (sender, args) => args.Handled = true;
                    if (_smoke)
                    {
                        webView.CoreWebView2.NavigationCompleted += async (sender, args) =>
                        {
                            try
                            {
                                _loaded = args.IsSuccess && await webView.CoreWebView2.ExecuteScriptAsync(
                                    "!!window.WHA && document.querySelectorAll('.mod-btn').length === 11 && !!document.querySelector('#mod-view .mod-title')") == "true";
                            }
                            catch { _loaded = false; }
                            if (!form.IsDisposed) form.Close();
                        };
                    }
                    else _loaded = true;
                    webView.CoreWebView2.Navigate(url + (_smoke ? "?nointro=1&mod=tester" : ""));
                }
                catch
                {
                    if (!_smoke) MessageBox(form.Handle, "WebView2 could not start. Check the installed runtime.", "WinHealthAudit", 0x10);
                    form.Close();
                }
            };

            Application.Run(form);
        }

        private static string ExtractEngine(string installDir)
        {
            var engine = Extract(installDir, "WinHealthAudit.Core.exe", false);
            if (engine != null) return engine;
            var local = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "WinHealthAudit.Core.exe");
            if (File.Exists(local)) return local;
            var inBin = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "bin", "WinHealthAudit.Core.exe");
            if (File.Exists(inBin)) return inBin;
            return null;
        }

        private static string FindEngine(string dir)
        {
            var nextToUs = Path.Combine(dir, "WinHealthAudit.Core.exe");
            if (File.Exists(nextToUs)) return nextToUs;
            var inBin = Path.Combine(dir, "bin", "WinHealthAudit.Core.exe");
            if (File.Exists(inBin)) return inBin;
            throw new FileNotFoundException("WinHealthAudit.Core.exe was not found.");
        }

        private static void ExtractGuiBundle(string dataDir)
        {
            using (var stream = Assembly.GetEntryAssembly().GetManifestResourceStream("gui.zip"))
            {
                if (stream == null) return;
                var zipPath = Path.Combine(Path.GetDirectoryName(dataDir), "gui.zip");
                var buffer = new MemoryStream();
                stream.CopyTo(buffer);
                var bytes = buffer.ToArray();
                var marker = Path.Combine(dataDir, "app.ps1");
                if (File.Exists(zipPath) && File.Exists(marker) && Same(File.ReadAllBytes(zipPath), bytes)) return;
                File.WriteAllBytes(zipPath, bytes);
                using (var archive = new ZipArchive(new MemoryStream(bytes), ZipArchiveMode.Read))
                {
                    foreach (var entry in archive.Entries)
                    {
                        if (string.IsNullOrEmpty(entry.Name)) continue;
                        var dest = Path.GetFullPath(Path.Combine(dataDir, entry.FullName));
                        if (!dest.StartsWith(Path.GetFullPath(dataDir) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) continue;
                        Directory.CreateDirectory(Path.GetDirectoryName(dest));
                        entry.ExtractToFile(dest, true);
                    }
                }
            }
        }

        private static string Extract(string dir, string name, bool required)
        {
            var target = Path.Combine(dir, name);
            using (var stream = Assembly.GetEntryAssembly().GetManifestResourceStream(name))
            {
                if (stream == null)
                {
                    if (required) throw new InvalidOperationException("missing embedded file: " + name);
                    return null;
                }
                var buffer = new MemoryStream();
                stream.CopyTo(buffer);
                var bytes = buffer.ToArray();
                if (!File.Exists(target) || !Same(File.ReadAllBytes(target), bytes))
                {
                    File.WriteAllBytes(target, bytes);
                }
            }
            return target;
        }

        private static bool Same(byte[] left, byte[] right)
        {
            if (left.Length != right.Length) return false;
            for (var index = 0; index < left.Length; index++)
            {
                if (left[index] != right[index]) return false;
            }
            return true;
        }

        private static bool IsPortFree(int port)
        {
            try
            {
                var l = new System.Net.Sockets.TcpListener(IPAddress.Loopback, port);
                l.Start();
                l.Stop();
                return true;
            }
            catch { return false; }
        }

        private static int FindFreePort()
        {
            var l = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 0);
            l.Start();
            int p = ((IPEndPoint)l.LocalEndpoint).Port;
            l.Stop();
            return p;
        }

        private static void StartServer(string script, string engine, string exePath, int port)
        {
            var winDir = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            var sysnativePs = Path.Combine(winDir, "Sysnative", "WindowsPowerShell", "v1.0", "powershell.exe");
            var psExe = File.Exists(sysnativePs) ? sysnativePs : "powershell.exe";

            var info = new ProcessStartInfo
            {
                FileName = psExe,
                Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + script +
                            "\" -NoBrowser -Port " + port +
                            " -Engine \"" + engine + "\"" +
                            " -Launcher \"" + exePath + "\"",
                WorkingDirectory = Path.GetDirectoryName(script),
                UseShellExecute = false,
                CreateNoWindow = true
            };
            if (_smoke)
            {
                info.EnvironmentVariables["LOCALAPPDATA"] = Environment.CurrentDirectory;
                info.Arguments += " -NoTray";
            }
            _serverProc = Process.Start(info);
        }

        private static bool PageUp(int port)
        {
            try
            {
                var request = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/");
                request.Timeout = 900;
                request.Proxy = null;
                using (var response = (HttpWebResponse)request.GetResponse())
                using (var reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
                {
                    var buffer = new char[400];
                    var read = reader.Read(buffer, 0, buffer.Length);
                    var head = new string(buffer, 0, read);
                    return head.IndexOf("WinHealthAudit", StringComparison.OrdinalIgnoreCase) >= 0;
                }
            }
            catch { return false; }
        }

        private static void WaitForServer(int port)
        {
            for (var attempt = 0; attempt < 80; attempt++)
            {
                if (_serverProc.HasExited) throw new InvalidOperationException("Local server exited.");
                if (PageUp(port)) return;
                Thread.Sleep(250);
            }
            throw new InvalidOperationException("The local server did not start on port " + port);
        }
    }
}
