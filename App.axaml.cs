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
    private WindowIcon? _iconRecording;
    private WindowIcon? _iconStopped;

    public override void Initialize()
    {
        AvaloniaXamlLoader.Load(this);
        ApplyTheme();
    }

    /// <summary>黒い画面に白い枠線と、黄色・水色だけを使うテーマ。足りない色は Dark から取る。</summary>
    public static readonly Avalonia.Styling.ThemeVariant Contrast = new("Contrast", Avalonia.Styling.ThemeVariant.Dark);
    public static readonly Avalonia.Media.Color Yellow = Avalonia.Media.Color.Parse("#E3D08A"), Cyan = Avalonia.Media.Color.Parse("#86C5D1");
    public static bool IsContrast => AppSettings.Theme == AppTheme.Contrast;
    private static readonly string[] Accents =
        { "", "Dark1", "Dark2", "Dark3", "Light1", "Light2", "Light3" };

    /// <summary>設定で選んだテーマにする。色の組は App.axaml にある。</summary>
    public void ApplyTheme()
    {
        // スイッチなどの色。ハイコントラストでは水色、ほかは Windows の強調色のまま
        foreach (var name in Accents)
            if (IsContrast) Resources["SystemAccentColor" + name] = Cyan;
            else Resources.Remove("SystemAccentColor" + name);
        RequestedThemeVariant = Variant;
    }

    private static Avalonia.Styling.ThemeVariant Variant => AppSettings.Theme switch
    {
        AppTheme.Contrast => Contrast,
        AppTheme.Light => Avalonia.Styling.ThemeVariant.Light,
        AppTheme.Dark => Avalonia.Styling.ThemeVariant.Dark,
        _ => Avalonia.Styling.ThemeVariant.Default
    };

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

            var openItem = new NativeMenuItem("パネルを開く");
            openItem.Click += (_, _) => _window?.TogglePanel();

            var settingsItem = new NativeMenuItem("設定");
            settingsItem.Click += (_, _) => _window?.ShowSettings();

            _toggleRecordItem = new NativeMenuItem("記録を停止");
            _toggleRecordItem.Click += (_, _) => _window?.ToggleRecording();

            var quitItem = new NativeMenuItem("終了");
            quitItem.Click += (_, _) => Quit(desktop);

            _tray = new TrayIcon
            {
                Icon = _iconRecording,
                ToolTipText = "History Recorder（記録中）",
                Menu = new NativeMenu { openItem, settingsItem, _toggleRecordItem, quitItem },
                IsVisible = true,
            };
            _tray.Clicked += (_, _) => _window?.TogglePanel();
            TrayIcon.SetIcons(this, new TrayIcons { _tray });

            // 2つ目の起動があったら、パネルを開く（自分で開いた時はパネルを出す）
            var showThread = new Thread(() =>
            {
                while (true)
                {
                    Program.ShowPanelEvent.WaitOne();
                    Avalonia.Threading.Dispatcher.UIThread.Post(() => _window?.ShowPanel());
                }
            })
            { IsBackground = true };
            showThread.Start();

            // 起動時は記録だけ始める。自分で開いた時（自動起動でない時）は
            // パネルも出す。自動で始まった時は出さない。
            var started = _window.StartRecording();
            UpdateTrayState();
            if (!Program.StartedViaAutoStart) _window.ShowPanel();

            // 初回のお知らせは、実際に記録が始まった時だけ出す
            if (started && !AppSettings.FirstRunNoticeShown)
            {
                AppSettings.MarkFirstRunNoticeShown();
                new NoticeWindow().Show();
            }
        }
        base.OnFrameworkInitializationCompleted();
    }

    internal static bool IsAutoStartEnabled()
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, writable: false);
            return key?.GetValue(RunValueName) != null;
        }
        catch { return false; }
    }

    internal static void SetAutoStartEnabled(bool enabled) => SetAutoStart(enabled);

    private static void SetAutoStart(bool enabled)
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKeyPath);
            if (key == null) return;
            if (enabled)
            {
                // 自動起動の時は /autostart を付けて、パネルを出さない側と区別する
                var exe = Environment.ProcessPath;
                if (exe != null) key.SetValue(RunValueName, $"\"{exe}\" /autostart");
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
            _toggleRecordItem.Header = recording ? "記録を停止" : "記録を開始";
    }

    private void Quit(IClassicDesktopStyleApplicationLifetime desktop)
    {
        if (_tray != null) _tray.IsVisible = false;
        _window?.Shutdown();
        desktop.Shutdown();
    }
}
