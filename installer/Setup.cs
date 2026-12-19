// The Cypher Planner installer. One exe that holds the app, installs it for the
// current user (no admin needed) and can remove it again. Build with build.ps1.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class Setup
{
    public const string Name = "Cypher Planner";
    public const string AppExe = "CypherPlanner.exe";
    const string UninstallExe = "Uninstall.exe";
    const string FileList = "installed-files.txt";
    const string RegKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\CypherPlanner";

    public static string DefaultDir
    {
        get
        {
            return Path.Combine(Environment.GetFolderPath(
                Environment.SpecialFolder.LocalApplicationData), "Programs", Name);
        }
    }

    static string StartMenuLink
    {
        get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), Name + ".lnk"); }
    }

    static string DesktopLink
    {
        get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Name + ".lnk"); }
    }

    [DllImport("user32.dll")]
    static extern bool SetProcessDPIAware();

    [STAThread]
    static int Main(string[] args)
    {
        SetProcessDPIAware();
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        bool silent = false, system = true, uninstall = false;
        string dir = null;
        foreach (string a in args)
        {
            if (a == "/silent") silent = true;
            else if (a == "/noshortcuts") system = false;
            else if (a == "/uninstall") uninstall = true;
            else if (a.StartsWith("/dir=")) dir = Path.GetFullPath(a.Substring(5));
        }

        if (Path.GetFileName(Application.ExecutablePath).Equals(UninstallExe, StringComparison.OrdinalIgnoreCase))
            uninstall = true;

        try
        {
            if (uninstall)
            {
                dir = dir ?? Path.GetDirectoryName(Application.ExecutablePath);
                if (!silent && MessageBox.Show("Remove " + Name + " from this computer?\n\n" +
                    "Your robot projects, paths and autos stay where they are.",
                    Name, MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                    return 0;
                Uninstall(dir, system);
                if (!silent) MessageBox.Show(Name + " was removed.", Name);
                return 0;
            }

            if (silent)
            {
                Install(dir ?? DefaultDir, system, system, null);
                return 0;
            }

            Application.Run(new SetupWindow(dir ?? DefaultDir, system));
            return 0;
        }
        catch (Exception ex)
        {
            if (!silent) MessageBox.Show(ex.Message, Name, MessageBoxButtons.OK, MessageBoxIcon.Error);
            else Console.Error.WriteLine(ex.Message);
            return 1;
        }
    }

    static void CheckNotRunning(string dir)
    {
        foreach (Process p in Process.GetProcessesByName("CypherPlanner"))
        {
            string path = null;
            try { path = p.MainModule.FileName; }
            catch { }
            if (path != null && path.StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase))
                throw new Exception("Please close " + Name + " first, then try again.");
        }
    }

    public static void Install(string dir, bool system, bool desktop, Action<int> progress)
    {
        CheckNotRunning(dir);
        Directory.CreateDirectory(dir);
        var written = new List<string>();

        using (Stream data = Assembly.GetExecutingAssembly().GetManifestResourceStream("app.zip"))
        using (var zip = new ZipArchive(data, ZipArchiveMode.Read))
        {
            int done = 0;
            foreach (ZipArchiveEntry entry in zip.Entries)
            {
                done++;
                if (entry.Name.Length == 0) continue;
                string relative = entry.FullName.Replace('/', '\\');
                string target = Path.GetFullPath(Path.Combine(dir, relative));
                if (!target.StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase))
                    throw new Exception("The installer file is damaged.");
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                entry.ExtractToFile(target, true);
                written.Add(relative);
                if (progress != null) progress(done * 100 / zip.Entries.Count);
            }
        }

        File.Copy(Application.ExecutablePath, Path.Combine(dir, UninstallExe), true);
        File.WriteAllLines(Path.Combine(dir, FileList), written.ToArray());

        if (!system) return;

        string exe = Path.Combine(dir, AppExe);
        Shortcut(StartMenuLink, exe);
        if (desktop) Shortcut(DesktopLink, exe);

        using (RegistryKey key = Registry.CurrentUser.CreateSubKey(RegKey))
        {
            key.SetValue("DisplayName", Name);
            key.SetValue("DisplayIcon", exe);
            key.SetValue("DisplayVersion", "1.0");
            key.SetValue("Publisher", "Cypher #4661");
            key.SetValue("InstallLocation", dir);
            key.SetValue("UninstallString", "\"" + Path.Combine(dir, UninstallExe) + "\"");
            key.SetValue("NoModify", 1, RegistryValueKind.DWord);
            key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
        }
    }

    static void Shortcut(string link, string target)
    {
        Type type = Type.GetTypeFromProgID("WScript.Shell");
        object shell = Activator.CreateInstance(type);
        object s = type.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { link });
        s.GetType().InvokeMember("TargetPath", BindingFlags.SetProperty, null, s, new object[] { target });
        s.GetType().InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, s,
            new object[] { Path.GetDirectoryName(target) });
        s.GetType().InvokeMember("Save", BindingFlags.InvokeMethod, null, s, null);
    }

    // Only removes what the installer put there, never a whole folder blindly
    static void Uninstall(string dir, bool system)
    {
        CheckNotRunning(dir);
        string list = Path.Combine(dir, FileList);
        if (!File.Exists(list)) throw new Exception("Nothing to remove in " + dir);

        var folders = new List<string>();
        foreach (string relative in File.ReadAllLines(list))
        {
            string target = Path.GetFullPath(Path.Combine(dir, relative));
            if (!target.StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase)) continue;
            if (File.Exists(target)) File.Delete(target);
            for (string f = Path.GetDirectoryName(target); f.Length > dir.Length; f = Path.GetDirectoryName(f))
                if (!folders.Contains(f)) folders.Add(f);
        }
        File.Delete(list);
        folders.Sort((a, b) => b.Length - a.Length);
        foreach (string f in folders)
            if (Directory.Exists(f) && Directory.GetFileSystemEntries(f).Length == 0) Directory.Delete(f);

        if (system)
        {
            if (File.Exists(StartMenuLink)) File.Delete(StartMenuLink);
            if (File.Exists(DesktopLink)) File.Delete(DesktopLink);
            Registry.CurrentUser.DeleteSubKeyTree(RegKey, false);
        }

        // The running uninstaller can't delete itself, so a hidden command does it a moment later
        var cmd = new ProcessStartInfo("cmd.exe",
            "/c ping 127.0.0.1 -n 3 >nul & del \"" + Path.Combine(dir, UninstallExe) + "\" & rmdir \"" + dir + "\"");
        cmd.WindowStyle = ProcessWindowStyle.Hidden;
        cmd.WorkingDirectory = Path.GetTempPath();
        Process.Start(cmd);
    }
}

class SetupWindow : Form
{
    static readonly Color Back = Color.FromArgb(10, 10, 10);
    static readonly Color Panel = Color.FromArgb(28, 28, 30);
    static readonly Color Yellow = Color.FromArgb(255, 214, 10);
    static readonly Color Muted = Color.FromArgb(160, 160, 165);

    readonly float k;
    readonly string dir;
    readonly bool system;
    readonly Image logo;
    readonly Label status;
    readonly Button action, close;
    readonly CheckBox desktop, launch;
    int progress = -1;
    bool installed;

    [DllImport("user32.dll")]
    static extern void ReleaseCapture();

    [DllImport("user32.dll")]
    static extern IntPtr SendMessage(IntPtr h, int msg, int w, int l);

    int S(int v) { return (int)Math.Round(v * k); }

    public SetupWindow(string dir, bool system)
    {
        this.dir = dir;
        this.system = system;
        using (Graphics g = CreateGraphics()) k = g.DpiX / 96f;

        Text = Setup.Name + " Setup";
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(S(520), S(470));
        BackColor = Back;
        ForeColor = Color.White;
        Font = new Font("Segoe UI", 10f);
        DoubleBuffered = true;
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        logo = Image.FromStream(Assembly.GetExecutingAssembly().GetManifestResourceStream("logo.png"));
        Region = new Region(Rounded(new Rectangle(0, 0, Width, Height), S(18)));

        close = Flat("✕", new Rectangle(S(472), S(10), S(38), S(32)), Back, Muted, 11f);
        close.Click += (s, e) => Close();

        desktop = Check("Add a desktop shortcut", S(318));
        launch = Check("Open " + Setup.Name + " when done", S(344));

        action = Flat("Install", new Rectangle(S(140), S(392), S(240), S(48)), Yellow, Back, 13f);
        action.Region = new Region(Rounded(new Rectangle(0, 0, action.Width, action.Height), action.Height));
        action.Click += (s, e) => Run();
        AcceptButton = action;

        status = new Label();
        status.Bounds = new Rectangle(S(30), S(266), S(460), S(46));
        status.TextAlign = ContentAlignment.MiddleCenter;
        status.ForeColor = Muted;
        status.BackColor = Back;
        status.Text = "Plan paths and autos for your FRC robot.\nInstalls for you only, no admin needed.";
        Controls.Add(status);

        MouseDown += (s, e) =>
        {
            if (e.Button != MouseButtons.Left) return;
            ReleaseCapture();
            SendMessage(Handle, 0xA1, 2, 0); // drag the window by its background
        };
        FormClosing += (s, e) => { if (progress >= 0 && !installed) e.Cancel = true; };
    }

    Button Flat(string text, Rectangle bounds, Color back, Color fore, float size)
    {
        var b = new Button();
        b.Text = text;
        b.Bounds = bounds;
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 0;
        b.BackColor = back;
        b.ForeColor = fore;
        b.Font = new Font("Segoe UI Semibold", size);
        b.Cursor = Cursors.Hand;
        Controls.Add(b);
        return b;
    }

    CheckBox Check(string text, int y)
    {
        var c = new CheckBox();
        c.Text = text;
        c.Checked = true;
        c.AutoSize = true;
        c.ForeColor = Color.White;
        c.BackColor = Back;
        Controls.Add(c);
        c.Location = new Point((ClientSize.Width - S(230)) / 2, y);
        return c;
    }

    static GraphicsPath Rounded(Rectangle r, int d)
    {
        var p = new GraphicsPath();
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.DrawImage(logo, new Rectangle(S(190), S(36), S(140), S(140)));

        var center = new StringFormat { Alignment = StringAlignment.Center };
        using (var title = new Font("Segoe UI", 24f, FontStyle.Bold))
            g.DrawString(Setup.Name, title, Brushes.White, new RectangleF(0, S(182), Width, S(52)), center);
        using (var team = new Font("Segoe UI Semibold", 10f))
        using (var yellow = new SolidBrush(Yellow))
            g.DrawString("by Cypher #4661", team, yellow, new RectangleF(0, S(234), Width, S(24)), center);

        if (progress >= 0)
        {
            var bar = new Rectangle(S(80), S(330), S(360), S(10));
            using (var back = new SolidBrush(Panel)) g.FillPath(back, Rounded(bar, bar.Height));
            bar.Width = Math.Max(bar.Height, bar.Width * progress / 100);
            using (var fill = new SolidBrush(Yellow)) g.FillPath(fill, Rounded(bar, bar.Height));
        }
    }

    void Run()
    {
        if (installed)
        {
            Close();
            return;
        }

        bool wantDesktop = desktop.Checked, wantLaunch = launch.Checked;
        desktop.Visible = launch.Visible = action.Visible = close.Visible = false;
        progress = 0;
        status.Text = "Installing...";
        Invalidate();

        var worker = new Thread(() =>
        {
            Exception error = null;
            try
            {
                int last = -1;
                Setup.Install(dir, system, system && wantDesktop, p =>
                {
                    if (p == last) return;
                    last = p;
                    BeginInvoke(new Action(() => { progress = p; Invalidate(); }));
                });
            }
            catch (Exception ex) { error = ex; }

            BeginInvoke(new Action(() => Finished(error, wantLaunch)));
        });
        worker.IsBackground = true;
        worker.Start();
    }

    void Finished(Exception error, bool wantLaunch)
    {
        close.Visible = action.Visible = true;
        if (error != null)
        {
            progress = -1;
            desktop.Visible = launch.Visible = true;
            status.Text = error.Message;
            action.Text = "Try again";
        }
        else
        {
            installed = true;
            progress = 100;
            status.Text = "All done. " + Setup.Name + " is in your Start menu.";
            action.Text = "Finish";
            if (wantLaunch)
            {
                Process.Start(Path.Combine(dir, Setup.AppExe));
                Close();
            }
        }
        Invalidate();
    }
}
