using System.Runtime.InteropServices;

namespace HistoryRecorder;

/// <summary>
/// 開くキー（Ctrl+Alt+H）を、専用のスレッドで RegisterHotKey して受ける。
/// ほかのアプリが先に使っていたら登録に失敗するので、その時は
/// Conflict が立ち、設定の画面で知らせる。
/// </summary>
public static class Hotkey
{
    private const int MOD_ALT = 0x0001;
    private const int MOD_CONTROL = 0x0002;
    private const int MOD_NOREPEAT = 0x4000;
    private const int WM_HOTKEY = 0x0312;
    private const int HotkeyId = 1;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr hWnd, int id, int fsModifiers, int vk);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [DllImport("user32.dll")]
    private static extern bool GetMessage(out Msg lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);
    [DllImport("user32.dll")]
    private static extern bool PeekMessage(out Msg lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax, uint wRemoveMsg);

    [StructLayout(LayoutKind.Sequential)]
    private struct Msg
    {
        public IntPtr Hwnd;
        public uint Message;
        public IntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public int PtX;
        public int PtY;
        public uint LPrivate;
    }

    private static Thread? _thread;
    private static Action? _onPressed;

    /// <summary>ほかのアプリが先にキーを使っていて、登録できなかった。</summary>
    public static bool Conflict { get; private set; }

    public static void Start(Action onPressed)
    {
        if (_thread != null) return;
        _onPressed = onPressed;
        _thread = new Thread(Run) { IsBackground = true, Name = "HistoryRecorder.Hotkey" };
        _thread.Start();
    }

    private static int VkFromLetter()
    {
        var c = AppSettings.HotkeyLetter.Length > 0 ? AppSettings.HotkeyLetter[0] : 'H';
        return c is >= 'A' and <= 'Z' ? c : Native.VK_H;
    }

    private static void Run()
    {
        // このスレッドにメッセージの受け取り口を作る
        PeekMessage(out _, IntPtr.Zero, 0, 0, 0);
        var vk = VkFromLetter();
        Conflict = !RegisterHotKey(IntPtr.Zero, HotkeyId,
            MOD_ALT | MOD_CONTROL | MOD_NOREPEAT, vk);
        try
        {
            // 設定でキーの文字が変わったら、登録し直す
            // （メッセージを待ちながら、時々確かめる形）
            while (true)
            {
                while (PeekMessage(out var msg, IntPtr.Zero, 0, 0, 1))
                {
                    if (msg.Message == WM_HOTKEY && (int)msg.WParam == HotkeyId)
                    {
                        // 使う設定の時だけ開く（登録は常にしておき、判定はこちらでする）
                        if (AppSettings.UseHotkey) _onPressed?.Invoke();
                    }
                }
                var want = VkFromLetter();
                if (want != vk)
                {
                    UnregisterHotKey(IntPtr.Zero, HotkeyId);
                    vk = want;
                    Conflict = !RegisterHotKey(IntPtr.Zero, HotkeyId,
                        MOD_ALT | MOD_CONTROL | MOD_NOREPEAT, vk);
                }
                Thread.Sleep(50);
            }
        }
        finally
        {
            UnregisterHotKey(IntPtr.Zero, HotkeyId);
        }
    }
}
