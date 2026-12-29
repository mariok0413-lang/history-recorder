using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Platform;
using Microsoft.Win32;

namespace HistoryRecorder;

public partial class App : Application
{
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValueName = "HistoryRecorder";

    private MainWindow? _window;
    private TrayIcon? _tray;
    private NativeMenuItem? _toggleRecordItem;
    private NativeMenuItem? _autoStartItem;
    private WindowIcon? _iconRecording;
    private WindowIcon? _iconStopped;

    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            // パネルを閉じてもアプリは終わらない。終了はトレイの「終了」だけ。
            desktop.ShutdownMode = ShutdownMode.OnExplicitShutdown;

            _window = new MainWindow();
            _window.RecordingStateChanged += UpdateTrayState;

            _iconRecording = LoadIcon("tray-record.ico");
            _iconStopped = LoadIcon("tray-stop.ico");

            var openItem = new NativeMenuItem("開く");
            openItem.Click += (_, _) => _window?.TogglePanel();

            _toggleRecordItem = new NativeMenuItem("記録を止める");
            _toggleRecordItem.Click += (_, _) => _window?.ToggleRecording();

            _autoStartItem = new NativeMenuItem("PCを付けた時に自動で開く")
            {
                ToggleType = NativeMenuItemToggleType.CheckBox,
                IsChecked = IsAutoStartEnabled(),
            };
            _autoStartItem.Click += (_, _) =>
            {
                var next = !IsAutoStartEnabled();
                SetAutoStart(next);
                if (_autoStartItem != null) _autoStartItem.IsChecked = next;
            };

            var quitItem = new NativeMenuItem("終了");
            quitItem.Click += (_, _) => Quit(desktop);

            _tray = new TrayIcon
            {
                Icon = _iconRecording,
                ToolTipText = "History Recorder（記録中）",
                Menu = new NativeMenu { openItem, _toggleRecordItem, _autoStartItem, quitItem },
                IsVisible = true,
            };
            _tray.Clicked += (_, _) => _window?.TogglePanel();
            TrayIcon.SetIcons(this, new TrayIcons { _tray });

            // 起動時はパネルを出さず、記録だけ始める
            var started = _window.StartRecording();
            UpdateTrayState();

            // 初回のお知らせは、実際に記録が始まった時だけ出す
            if (started && !AppSettings.FirstRunNoticeShown)
            {
                AppSettings.MarkFirstRunNoticeShown();
                new NoticeWindow().Show();
            }
        }
        base.OnFrameworkInitializationCompleted();
    }

    private static bool IsAutoStartEnabled()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: false);
            return key?.GetValue(RunValueName) != null;
        }
        catch { return false; }
    }

    private static void SetAutoStart(bool enabled)
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: true);
            if (key == null) return;
            if (enabled)
            {
                var exe = Environment.ProcessPath;
                if (exe != null) key.SetValue(RunValueName, $"\"{exe}\"");
            }
            else
            {
                key.DeleteValue(RunValueName, throwOnMissingValue: false);
            }
        }
        catch { /* best effort */ }
    }

    private static WindowIcon LoadIcon(string name)
    {
        using var stream = AssetLoader.Open(new Uri($"avares://HistoryRecorder/Assets/{name}"));
        return new WindowIcon(stream);
    }

    private void UpdateTrayState()
    {
        if (_tray == null || _window == null) return;
        var recording = _window.IsRecording;
        _tray.Icon = recording ? _iconRecording : _iconStopped;
        _tray.ToolTipText = recording ? "History Recorder（記録中）" : "History Recorder（停止中）";
        if (_toggleRecordItem != null)
            _toggleRecordItem.Header = recording ? "記録を止める" : "記録を再開する";
    }

    private void Quit(IClassicDesktopStyleApplicationLifetime desktop)
    {
        if (_tray != null) _tray.IsVisible = false;
        _window?.Shutdown();
        desktop.Shutdown();
    }
}
