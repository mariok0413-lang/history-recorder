using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;

namespace HistoryRecorder;

/// <summary>クリックの画像に写してはいけないウィンドウが、画面のどこに見えているかを調べる。
/// Mac版は撮る時に除けるが、Windows では画面をそのまま写すので、見えている所を塗りつぶす。</summary>
internal static class HiddenWindows
{
    /// <summary>area の中で、hide に当てはまるアプリが見えている所（画面の座標）。調べられない時は例外を出す
    /// （写してよいか分からない画像を残さないため）。</summary>
    public static Region Visible(Rectangle area, Func<int, string, string, bool> hide)
    {
        var windows = new List<IntPtr>();
        if (!EnumWindows((window, _) => { windows.Add(window); return true; }, IntPtr.Zero)) throw new Win32Exception();

        var names = new Dictionary<int, string?>();
        var found = new Region();
        found.MakeEmpty();
        using var covered = new Region(); // もっと手前のウィンドウで、確実に隠れている所
        covered.MakeEmpty();
        foreach (var window in windows) // 手前から順に並んでいる
        {
            if (!IsWindowVisible(window) || IsIconic(window) || IsCloaked(window)) continue;
            if (Shape(window) is not { } shape) continue; // 調べている間に閉じた
            using (shape)
            {
                shape.Intersect(area);
                if (IsEmpty(shape)) continue;
                if (IsHidden(window, names, hide))
                {
                    shape.Exclude(covered);
                    found.Union(shape);
                }
                else if (IsSolid(window) && Frame(window) is { } frame)
                {
                    // 縁は薄く透け、角は丸いことがあり、そこから後ろが見えるので、隠れているとは数えない
                    const int edge = 3, corner = 12;
                    covered.Union(Rectangle.Intersect(area, Rectangle.Inflate(frame, -corner, -edge)));
                    covered.Union(Rectangle.Intersect(area, Rectangle.Inflate(frame, -edge, -corner)));
                }
            }
        }
        return found;
    }

    private static bool IsEmpty(Region region) => region.GetRegionScans(new System.Drawing.Drawing2D.Matrix()).Length == 0;

    private static bool IsHidden(IntPtr window, Dictionary<int, string?> names, Func<int, string, string, bool> hide)
    {
        bool Hides(IntPtr one)
        {
            GetWindowThreadProcessId(one, out var id);
            var pid = (int)id;
            if (pid == 0) return false; // もう閉じている
            if (!names.TryGetValue(pid, out var name)) names[pid] = name = NameOf(pid);
            // 誰の物か分からない時は、写さない方にする
            return name == null || hide(pid, name, Title(one));
        }
        if (Hides(window)) return true;
        // ストアのアプリは、外側の枠だけ Windows の部品が持っている
        GetWindowThreadProcessId(window, out var owner);
        if (names.GetValueOrDefault((int)owner) != "ApplicationFrameHost") return false;
        var inside = false;
        EnumChildWindows(window, (child, _) =>
        {
            inside = Hides(child);
            return !inside;
        }, IntPtr.Zero);
        return inside;
    }

    private static string? NameOf(int pid)
    {
        try
        {
            using var process = Process.GetProcessById(pid);
            return process.ProcessName;
        }
        catch { return null; }
    }

    private static string Title(IntPtr window)
    {
        var text = new StringBuilder(512);
        GetWindowText(window, text, text.Capacity);
        return text.ToString();
    }

    /// <summary>見えている形。一部だけを窓として使っているアプリ（このアプリのパネルなど）は、その形にする。</summary>
    private static Region? Shape(IntPtr window)
    {
        if (!GetWindowRect(window, out var rect)) return null;
        var handle = CreateRectRgn(0, 0, 0, 0);
        try
        {
            if (GetWindowRgn(window, handle) != 0)
            {
                var shape = Region.FromHrgn(handle);
                shape.Translate(rect.Left, rect.Top);
                return shape;
            }
        }
        finally { DeleteObject(handle); }
        return new Region(rect.ToRectangle());
    }

    /// <summary>影や、見えない縁を除いた枠</summary>
    private static Rectangle? Frame(IntPtr window) =>
        DwmGetWindowAttribute(window, 9, out RECT rect, Marshal.SizeOf<RECT>()) == 0 ? rect.ToRectangle() : null;

    /// <summary>別の仮想デスクトップにあるなど、画面には出ていない</summary>
    private static bool IsCloaked(IntPtr window) => DwmGetWindowAttribute(window, 14, out int cloaked, sizeof(int)) == 0 && cloaked != 0;

    /// <summary>後ろが透けないと言い切れるウィンドウか。透けるかもしれない物は、後ろを隠しているとは数えない。</summary>
    private static bool IsSolid(IntPtr window)
    {
        const long transparent = 0x20, layered = 0x80000, noSurface = 0x200000, caption = 0xC00000;
        var (style, extra) = ((long)GetWindowLongPtr(window, -16), (long)GetWindowLongPtr(window, -20));
        if ((extra & transparent) != 0) return false;
        if ((extra & layered) != 0 && !(GetLayeredWindowAttributes(window, out _, out var alpha, out var flags) && (flags & 1) == 0 && ((flags & 2) == 0 || alpha == 255))) return false;
        if ((extra & noSurface) != 0 && (style & caption) != caption) return false;
        var handle = CreateRectRgn(0, 0, 0, 0);
        try { return GetWindowRgn(window, handle) == 0; }
        finally { DeleteObject(handle); }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left, Top, Right, Bottom;
        public readonly Rectangle ToRectangle() => Rectangle.FromLTRB(Left, Top, Right, Bottom);
    }

    private delegate bool Each(IntPtr window, IntPtr value);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool EnumWindows(Each each, IntPtr value);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, Each each, IntPtr value);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32.dll")] private static extern int GetWindowRgn(IntPtr window, IntPtr region);
    [DllImport("user32.dll")] private static extern IntPtr GetWindowLongPtr(IntPtr window, int index);
    [DllImport("user32.dll")] private static extern bool GetLayeredWindowAttributes(IntPtr window, out uint key, out byte alpha, out uint flags);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr item);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int kind, out RECT value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int kind, out int value, int size);
}
