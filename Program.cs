using Avalonia;

namespace HistoryRecorder;

internal static class Program
{
    private static Mutex? _singleInstance;

    [STAThread]
    public static void Main(string[] args)
    {
        // 二重起動を防ぐ。2つ目は自動で終了する。
        _singleInstance = new Mutex(initiallyOwned: true, "HistoryRecorder.SingleInstance", out var createdNew);
        if (!createdNew) return;

        BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }

    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UsePlatformDetect()
            .LogToTrace();
}
