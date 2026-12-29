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

    private static void Run()
    {
        // このスレッドにメッセージの受け取り口を作る
        PeekMessage(out _, IntPtr.Zero, 0, 0, 0);
        Conflict = !RegisterHotKey(IntPtr.Zero, HotkeyId,
            MOD_ALT | MOD_CONTROL | MOD_NOREPEAT, Native.VK_H);
        try
        {
            while (GetMessage(out var msg, IntPtr.Zero, 0, 0))
            {
                if (msg.Message == WM_HOTKEY && (int)msg.WParam == HotkeyId)
                {
                    // 使う設定の時だけ開く（登録は常にしておき、判定はこちらでする）
                    if (AppSettings.UseHotkey) _onPressed?.Invoke();
                }
            }
        }
        finally
        {
            UnregisterHotKey(IntPtr.Zero, HotkeyId);
        }
    }
}
