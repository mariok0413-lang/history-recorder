using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using Interop.UIAutomationClient;

namespace HistoryRecorder;

public sealed class ForegroundInfo
{
    public string ProcessName { get; init; } = "";
    public int ProcessId { get; init; }
    public string WindowTitle { get; init; } = "";
}

public sealed class ElementInfo
{
    public string Name { get; init; } = "";
    /// <summary>部品の種類（Button / Edit / ListItem など）。取れない時は空。</summary>
    public string ControlType { get; init; } = "";
    /// <summary>その部品を持っているアプリのプロセス名。取れない時は空。</summary>
    public string ProcessName { get; init; } = "";
    /// <summary>項目の種類の説明（エクスプローラーでは「ファイル フォルダー」
    /// 「テキスト ドキュメント」など、Windows の表示言語で返る）。
    /// フォルダかファイルかの見分けに使う。取れない時は空。</summary>
    public string ItemType { get; init; } = "";
    public Rectangle Bounds { get; init; }
    public bool HasBounds { get; init; }
}

public static class Native
{
    // ---------- 前面ウィンドウ ----------
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, char[] text, int count);

    /// <summary>窓の題名に「打った文字そのもの」が出てしまうアプリ。
    /// メモ帳は保存前の文の最初の行が題名に出るため、題名を記録すると
    /// 「打った文字は記録しない」という約束に触れてしまう。
    /// このアプリでは題名を残さず、アプリの名前だけにする
    /// （保存したファイルの名前も出なくなるが、保存前かどうかを
    /// 確実に見分けるのは難しいので、安全な方に倒す。Mac版と共通の決め）。</summary>
    private static readonly string[] TitleHiddenProcesses = { "Notepad", "Microsoft.Notes", "StikyNot" };

    public static bool IsTitleHiddenProcess(string processName) =>
        TitleHiddenProcesses.Any(p => string.Equals(p, processName, StringComparison.OrdinalIgnoreCase));

    public static ForegroundInfo GetForeground()
    {
        var info = new ForegroundInfo();
        try
        {
            var hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return info;
            GetWindowThreadProcessId(hwnd, out var pid);
            var buf = new char[512];
            var len = GetWindowText(hwnd, buf, buf.Length);
            var title = len > 0 ? new string(buf, 0, len) : "";
            var procName = "";
            try { procName = Process.GetProcessById((int)pid).ProcessName; } catch { }
            if (IsTitleHiddenProcess(procName)) title = "";
            return new ForegroundInfo { ProcessName = procName, ProcessId = (int)pid, WindowTitle = title };
        }
        catch { return info; }
    }

    // ---------- 前面ウィンドウの受け渡し ----------
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);

    /// <summary>今前面にいる窓のハンドル。端から出した時に、入力の向きを戻すために使う。</summary>
    public static IntPtr ForegroundHandle()
    {
        try { return GetForegroundWindow(); } catch { return IntPtr.Zero; }
    }

    public static void SetForeground(IntPtr hWnd)
    {
        try { SetForegroundWindow(hWnd); } catch { }
    }

    // ---------- 入力を奪わない表示（端から出した時） ----------
    [DllImport("user32.dll")] private static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] private static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
    private const int GWL_EXSTYLE = -20;
    private const long WS_EX_NOACTIVATE = 0x08000000L;

    /// <summary>窓を「押しても入力が移らない」形にする／戻す。</summary>
    public static void SetNoActivate(IntPtr hWnd, bool on)
    {
        if (hWnd == IntPtr.Zero) return;
        try
        {
            var ex = GetWindowLongPtr(hWnd, GWL_EXSTYLE).ToInt64();
            ex = on ? ex | WS_EX_NOACTIVATE : ex & ~WS_EX_NOACTIVATE;
            SetWindowLongPtr(hWnd, GWL_EXSTYLE, new IntPtr(ex));
        }
        catch { }
    }

    // ---------- Windows の強調色 ----------
    /// <summary>Windows の設定の強調色（ARGB）。取れない時は null。</summary>
    public static uint? TryGetAccentArgb()
    {
        try
        {
            using var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\DWM");
            return key?.GetValue("ColorizationColor") is int i ? (uint)i : null;
        }
        catch { return null; }
    }

    // ---------- 場所から窓の持ち主を取る ----------
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(System.Drawing.Point pt);

    /// <summary>その場所にある窓を持っているアプリのプロセス名。
    /// 部品（UI Automation）が取れない時の代わりに使う。取れない時は空。</summary>
    public static string WindowOwnerProcessName(System.Drawing.Point pt)
    {
        try
        {
            var h = WindowFromPoint(pt);
            if (h == IntPtr.Zero) return "";
            GetWindowThreadProcessId(h, out var pid);
            return pid > 0 ? Process.GetProcessById((int)pid).ProcessName : "";
        }
        catch { return ""; }
    }

    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hWnd, System.Text.StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hWnd, System.Text.StringBuilder lpClassName, int nMaxCount);
    private const uint GA_ROOT = 2;

    /// <summary>その場所にある一番外側の窓の題名と種類。
    /// 「そのアプリの一番前の窓」ではなく「その場所の窓」から取る
    /// （エクスプローラーを2つ並べて運ぶ時に、場所を取り違えないため）。</summary>
    public static (string Title, string ClassName) WindowInfoAtPoint(System.Drawing.Point pt)
    {
        try
        {
            var h = WindowFromPoint(pt);
            if (h == IntPtr.Zero) return ("", "");
            var root = GetAncestor(h, GA_ROOT);
            if (root == IntPtr.Zero) root = h;
            var title = new System.Text.StringBuilder(512);
            GetWindowText(root, title, title.Capacity);
            var cls = new System.Text.StringBuilder(256);
            GetClassName(root, cls, cls.Capacity);
            return (title.ToString(), cls.ToString());
        }
        catch { return ("", ""); }
    }

    /// <summary>その場所にあるエクスプローラーの窓が開いているフォルダの
    /// パス。Windows のシェルの窓一覧から、場所の窓と一致する物を探す。
    /// フォルダの中身は読まない。取れない時は空。</summary>
    public static string ExplorerFolderPathAtPoint(Point pt)
    {
        try
        {
            var h = WindowFromPoint(pt);
            if (h == IntPtr.Zero) return "";
            var root = GetAncestor(h, GA_ROOT);
            if (root == IntPtr.Zero) root = h;
            var shellType = Type.GetTypeFromProgID("Shell.Application");
            if (shellType == null) return "";
            dynamic shell = Activator.CreateInstance(shellType)!;
            foreach (dynamic w in shell.Windows())
            {
                try
                {
                    if ((long)w.HWND != root.ToInt64()) continue;
                    string url = w.LocationURL ?? "";
                    if (url.StartsWith("file:", StringComparison.OrdinalIgnoreCase))
                        return new Uri(url).LocalPath;
                    return "";
                }
                catch { }
            }
        }
        catch { }
        return "";
    }

    // ---------- クリップボード ----------
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();

    // ---------- 仮想画面（全モニタの範囲） ----------
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    public static Rectangle VirtualScreen => Rectangle.FromLTRB(
        GetSystemMetrics(76), GetSystemMetrics(77),
        GetSystemMetrics(76) + GetSystemMetrics(78),
        GetSystemMetrics(77) + GetSystemMetrics(79));

    // ---------- フック ----------
    public const int WH_MOUSE_LL = 14;
    public const int WH_KEYBOARD_LL = 13;
    public const int WM_LBUTTONDOWN = 0x0201;
    public const int WM_LBUTTONUP = 0x0202;
    public const int WM_KEYDOWN = 0x0100;
    public const int WM_SYSKEYDOWN = 0x0104;

    public delegate IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern IntPtr SetWindowsHookEx(int idHook, HookProc proc, IntPtr hMod, uint threadId);
    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")]
    public static extern IntPtr CallNextHookEx(IntPtr hook, int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr GetModuleHandle(string? name);
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int vKey);

    public const int VK_CONTROL = 0x11;
    public const int VK_SHIFT = 0x10;
    public const int VK_INSERT = 0x2D;
    public const int VK_DELETE = 0x2E;
    public const int VK_V = 0x56;
    public const int VK_X = 0x58;

    public static bool IsKeyDown(int vk) => (GetAsyncKeyState(vk) & 0x8000) != 0;

    [StructLayout(LayoutKind.Sequential)]
    public struct MsLlHookStruct
    {
        public Point Pt;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct KbLlHookStruct
    {
        public uint VkCode;
        public uint ScanCode;
        public uint Flags;
        public uint Time;
        public IntPtr ExtraInfo;
    }

    // ---------- UI Automation：クリック位置の部品 ----------
    /// <summary>「押した物」として意味のある部品の種類。点の場所にある
    /// 小さい部品（文字や内側の部品）から、親をたどって探す時に使う。</summary>
    private static readonly HashSet<string> InterestingTypes = new()
    {
        "Button", "CheckBox", "ComboBox", "Hyperlink", "ListItem", "MenuItem",
        "RadioButton", "TabItem", "TreeItem", "DataItem", "SplitButton"
    };

    private static ElementInfo DescribeElement(IUIAutomationElement el)
    {
        var name = "";
        try { name = el.CurrentName ?? ""; } catch { }
        var controlType = "";
        try { controlType = ControlTypeName(el.CurrentControlType); } catch { }
        var ownerName = "";
        try
        {
            var pid = el.CurrentProcessId;
            if (pid > 0) ownerName = Process.GetProcessById(pid).ProcessName;
        }
        catch { }
        var itemType = "";
        try { itemType = el.CurrentItemType ?? ""; } catch { }
        var hasBounds = false;
        var bounds = Rectangle.Empty;
        try
        {
            var r = el.CurrentBoundingRectangle;
            if (r.right > r.left && r.bottom > r.top)
            {
                bounds = Rectangle.FromLTRB(r.left, r.top, r.right, r.bottom);
                hasBounds = true;
            }
        }
        catch { }
        return new ElementInfo
        {
            Name = name, ControlType = controlType, ProcessName = ownerName,
            ItemType = itemType, Bounds = bounds, HasBounds = hasBounds
        };
    }

    public static ElementInfo? ElementAtPoint(Point pt)
    {
        try
        {
            var uia = new CUIAutomation();
            var el = uia.ElementFromPoint(new tagPOINT { x = pt.X, y = pt.Y });
            if (el == null) return null;
            var rawType = "";
            try { rawType = ControlTypeName(el.CurrentControlType); } catch { }
            // 文字を入力する所が点の場所そのものなら、親はたどらない
            // （入力欄の名前は読まない決めを、親の部品で破らないため）。
            // ただしエクスプローラーの一覧では、項目の内側の部品（Edit）が
            // 返ることがあり、そのままだと項目と判定できずドラッグが
            // 記録されない。持ち主が explorer の時だけ、親をたどって
            // 項目（ListItem など）を探す（ファイル名は打った文字ではない）
            if (rawType is "Edit" or "Document")
            {
                var owner = "";
                try { owner = Process.GetProcessById(el.CurrentProcessId).ProcessName; } catch { }
                if (string.Equals(owner, "explorer", StringComparison.OrdinalIgnoreCase))
                {
                    var curE = el;
                    for (var i = 0; i < 8 && curE != null; i++)
                    {
                        var t = "";
                        try { t = ControlTypeName(curE.CurrentControlType); } catch { }
                        if (t is "ListItem" or "DataItem" or "TreeItem") return DescribeElement(curE);
                        try { curE = uia.RawViewWalker.GetParentElement(curE); }
                        catch { break; }
                    }
                }
                return DescribeElement(el);
            }
            // 点の場所にあるのが内側の小さい部品の時は、親を最大8段まで
            // たどって「押した物」らしい部品を探す。エクスプローラーの
            // 一覧では、項目の内側の部品が返って項目と判定できない
            // ことがあり、そのままだとドラッグが記録されなかったため。
            var cur = el;
            for (var i = 0; i < 8 && cur != null; i++)
            {
                var t = "";
                try { t = ControlTypeName(cur.CurrentControlType); } catch { }
                if (InterestingTypes.Contains(t)) return DescribeElement(cur);
                if (i == 7) break;
                try { cur = uia.RawViewWalker.GetParentElement(cur); }
                catch { break; }
            }
            return DescribeElement(el);
        }
        catch { return null; }
    }

    /// <summary>UI Automation の部品の種類の番号を名前に変える（必要な物だけ）。</summary>
    private static string ControlTypeName(int id) => id switch
    {
        50000 => "Button",
        50002 => "CheckBox",
        50003 => "ComboBox",
        50004 => "Edit",
        50005 => "Hyperlink",
        50007 => "ListItem",
        50011 => "MenuItem",
        50013 => "RadioButton",
        50018 => "TabItem",
        50024 => "TreeItem",
        50029 => "DataItem",
        50030 => "Document",
        50031 => "SplitButton",
        50032 => "Window",
        50033 => "Pane",
        _ => ""
    };

    // ---------- 前面ウィンドウの大きさ（全画面の判定） ----------
    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    /// <summary>前面のアプリが画面いっぱい（全画面）かどうか。</summary>
    public static bool IsForegroundFullscreen()
    {
        try
        {
            var hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return false;
            if (!GetWindowRect(hwnd, out var r)) return false;
            var w = GetSystemMetrics(0);
            var h = GetSystemMetrics(1);
            if (r.Left > 0 || r.Top > 0 || r.Right < w || r.Bottom < h) return false;
            var fg = GetForeground();
            // デスクトップ（explorer）も画面いっぱいだが、全画面とは扱わない
            return fg.ProcessName != "explorer";
        }
        catch { return false; }
    }

    /// <summary>マウスのボタンが押されているか（左・右）。</summary>
    public static bool IsMouseButtonDown() => IsKeyDown(0x01) || IsKeyDown(0x02);

    public const int VK_H = 0x48;
    public const int VK_MENU = 0x12;

    // ---------- スクリーンショット（赤いターゲット付き） ----------
    /// <summary>
    /// クリック点を中心に切り抜いて保存する。部品の枠が取れていればその枠に、
    /// 取れなければクリック点を中心にした固定の四角に、赤い枠を描く。
    /// hide に当てはまるアプリ（除外したアプリなど）が近くに見えている時は、その部分を塗りつぶす。
    /// </summary>
    public static string? CaptureWithTarget(Point click, ElementInfo? element, Func<int, string, string, bool> hide)
    {
        try
        {
            const int cropW = 560, cropH = 360, fallbackBox = 76;
            var screen = VirtualScreen;
            var left = Math.Max(screen.Left, Math.Min(click.X - cropW / 2, screen.Right - cropW));
            var top = Math.Max(screen.Top, Math.Min(click.Y - cropH / 2, screen.Bottom - cropH));
            using var bmp = new Bitmap(cropW, cropH, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                // 写す間に動いたり閉じたりしても漏れないよう、写す前と後の両方で調べる
                var area = new Rectangle(left, top, cropW, cropH);
                using var hidden = HiddenWindows.Visible(area, hide);
                g.CopyFromScreen(left, top, 0, 0, new Size(cropW, cropH), CopyPixelOperation.SourceCopy);
                using var after = HiddenWindows.Visible(area, hide);
                hidden.Union(after);
                hidden.Translate(-left, -top);
                g.FillRegion(Brushes.Gray, hidden);
                Rectangle box;
                if (element is { HasBounds: true })
                {
                    var b = element.Bounds;
                    box = new Rectangle(b.X - left, b.Y - top, b.Width, b.Height);
                    // 切り抜き範囲から大きくはみ出す枠は信用しない（画面全体など）
                    if (box.Width > cropW * 0.98 && box.Height > cropH * 0.98)
                        box = Fallback();
                }
                else box = Fallback();
                using var pen = new Pen(Color.FromArgb(255, 69, 58), 3);
                g.DrawRectangle(pen, box);
                using var pen2 = new Pen(Color.White, 1);
                g.DrawRectangle(pen2, box.X - 2, box.Y - 2, box.Width + 4, box.Height + 4);
                Rectangle Fallback() => new(click.X - left - fallbackBox / 2, click.Y - top - fallbackBox / 2, fallbackBox, fallbackBox);
            }
            var name = $"click-{DateTime.Now:yyyyMMdd-HHmmss-fff}.png";
            bmp.Save(Path.Combine(Store.ImgDir, name), ImageFormat.Png);
            return name;
        }
        catch { return null; }
    }
}
