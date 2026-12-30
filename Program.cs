using Avalonia;

namespace HistoryRecorder;

internal static class Program
{
    private static Mutex? _singleInstance;

    /// <summary>PC起動時の自動起動で始まったかどうか（レジストリから
    /// /autostart 付きで呼ばれる）。自動の時はパネルを出さず記録だけ始める。</summary>
    public static bool StartedViaAutoStart { get; private set; }

    /// <summary>2つ目の起動があった時に、動いている方へ「パネルを開く」を伝える合図。</summary>
    public static readonly EventWaitHandle ShowPanelEvent =
        new(false, EventResetMode.AutoReset, "HistoryRecorder.ShowPanel");

    [STAThread]
    public static void Main(string[] args)
    {
        StartedViaAutoStart = args.Contains("/autostart");

        // 二重起動を防ぐ。2つ目は、動いている方にパネルを開かせてから終了する。
        _singleInstance = new Mutex(initiallyOwned: true, "HistoryRecorder.SingleInstance", out var createdNew);
        if (!createdNew)
        {
            try { ShowPanelEvent.Set(); } catch { }
            return;
        }

        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }

    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            // 英数字は Segoe UI、日本語は Yu Gothic UI（Windows の設定画面と同じ組み合わせ）で出す
            .With(new Avalonia.Media.FontManagerOptions
            {
                DefaultFamilyName = "Segoe UI",
                FontFallbacks = new[]
                {
                    new Avalonia.Media.FontFallback { FontFamily = "Yu Gothic UI" },
                    new Avalonia.Media.FontFallback { FontFamily = "Meiryo UI" }
                }
            })
            .LogToTrace();
}
