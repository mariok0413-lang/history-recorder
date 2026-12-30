using System.Diagnostics;
using Avalonia;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.Threading;
using Avalonia.VisualTree;

namespace HistoryRecorderSetup;

public partial class MainWindow : Window
{
    // Clean light palette with timer-driven motion, following
    // StowBoard's setup: pages fade and float up, the progress bar
    // glides, log lines rise in, the completion check springs in.
    // An install error turns the progress bar, heading and status
    // line red (ApplyErrorTheme).
    private static readonly IBrush ErrorBrush = new SolidColorBrush(Color.Parse("#FF3B30"));
    private static readonly IBrush CheckBrush = new SolidColorBrush(Color.Parse("#34C759"));
    private static readonly IBrush LogTextBrush = new SolidColorBrush(Color.Parse("#1D1D1F"));
    private bool _errorTheme;
    private DispatcherTimer? _progressTimer;

    public MainWindow(bool uninstallMode, bool updateMode = false)
    {
        InitializeComponent();
        TitleText.Text = Strings.SetupTitle;
        LoadIcon();

        CloseButton.Click += (_, _) => Close();
        MinButton.Click += (_, _) => WindowState = WindowState.Minimized;
        TitleBar.PointerPressed += TitleBar_PointerPressed;
        Opened += (_, _) => FadeSlideIn(uninstallMode ? PageUninstall : Page1);

        if (updateMode && !uninstallMode)
        {
            // アップデートの時は、確認の画面を挟まずに入れ替えて、
            // 終わったらアプリを開き直す。今の自動起動の選び方は変えない
            Page1.IsVisible = false;
            Opened += async (_, _) => await RunUpdateInstallAsync();
        }

        if (uninstallMode)
        {
            Page1.IsVisible = false;
            PageUninstall.IsVisible = true;
            UninstallHeadingText.Text = Strings.UninstallHeading;
            UninstallBodyText.Text = Strings.UninstallBody;
            UninstallButton.Content = Strings.Uninstall;
            CancelButton.Content = Strings.Cancel;
            StatusText.Text = Strings.Ready;
            UninstallButton.Click += UninstallButton_Click;
            CancelButton.Click += (_, _) => Close();
        }
        else
        {
            VersionText.Text = $"{Strings.VersionLabel} {Paths.DisplayVersion}";
            HeadingText.Text = Strings.InstallHeading;
            DescText.Text = Strings.Description;
            LocLabel.Text = Strings.InstallLocationLabel;
            PathText.Text = Paths.InstallDir;
            AutoStartCheck.Content = Strings.AutoStart;
            AutoStartCheck.IsChecked = false; // auto-start only when the user chooses it
            StartMenuCheck.Content = Strings.StartMenu;
            StartMenuCheck.IsChecked = true;
            InstallButton.Content = Strings.Install;
            InstallingText.Text = Strings.Installing;
            CompleteText.Text = Strings.CompleteHeading;
            CompleteHintText.Text = Strings.CompleteHint;
            LaunchCheck.Content = Strings.LaunchNow;
            LaunchCheck.IsChecked = true;
            DoneButton.Content = Strings.Done;
            StatusText.Text = Strings.Ready;
            InstallButton.Click += InstallButton_Click;
            DoneButton.Click += DoneButton_Click;
        }
    }

    private void LoadIcon()
    {
        try
        {
            using (var png = AssetLoader.Open(new Uri("avares://HistoryRecorderSetup/Assets/icon.png")))
                AppIcon.Source = new Bitmap(png);
            using (var ico = AssetLoader.Open(new Uri("avares://HistoryRecorderSetup/app.ico")))
                Icon = new WindowIcon(ico);
        }
        catch { /* icon is decorative */ }
    }

    private void TitleBar_PointerPressed(object? sender, PointerPressedEventArgs e)
    {
        var src = e.Source as Visual;
        while (src is not null)
        {
            if (src is Button) return;
            src = src.GetVisualParent();
        }
        if (e.GetCurrentPoint(this).Properties.IsLeftButtonPressed)
            BeginMoveDrag(e);
    }

    // Timer-driven fade/slide (an Avalonia Animation's clock could
    // stall on some PCs and leave content invisible; a DispatcherTimer
    // always completes, and the guard timer forces the final state).
    private static void FadeSlideIn(Control control, double offset = 16, int durationMs = 460)
    {
        var ease = new QuinticEaseOut();
        var transform = new TranslateTransform(0, offset);
        control.RenderTransform = transform;
        control.Opacity = 0;
        var sw = Stopwatch.StartNew();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        timer.Tick += (_, _) =>
        {
            double t = Math.Min(1.0, sw.Elapsed.TotalMilliseconds / durationMs);
            double e = ease.Ease(t);
            control.Opacity = e;
            transform.Y = offset * (1 - e);
            if (t >= 1.0)
            {
                timer.Stop();
                control.Opacity = 1;
                transform.Y = 0;
            }
        };
        timer.Start();

        var guard = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(durationMs + 600) };
        guard.Tick += (_, _) =>
        {
            guard.Stop();
            control.Opacity = 1;
            transform.Y = 0;
        };
        guard.Start();
    }

    private static void PopIn(Control control)
    {
        control.RenderTransformOrigin = new RelativePoint(0.5, 0.5, RelativeUnit.Relative);
        var transform = new ScaleTransform(0.4, 0.4);
        control.RenderTransform = transform;
        control.Opacity = 0;
        var cues = new[] { 0.0, 0.5, 0.75, 1.0 };
        var opacities = new[] { 0.0, 1.0, 1.0, 1.0 };
        var scales = new[] { 0.4, 1.06, 0.98, 1.0 };
        const double durationMs = 620;
        var sw = Stopwatch.StartNew();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        timer.Tick += (_, _) =>
        {
            double t = Math.Min(1.0, sw.Elapsed.TotalMilliseconds / durationMs);
            int seg = 0;
            while (seg < cues.Length - 2 && t > cues[seg + 1]) seg++;
            double span = cues[seg + 1] - cues[seg];
            double local = span <= 0 ? 0 : (t - cues[seg]) / span;
            control.Opacity = opacities[seg] + (opacities[seg + 1] - opacities[seg]) * local;
            double s = scales[seg] + (scales[seg + 1] - scales[seg]) * local;
            transform.ScaleX = s;
            transform.ScaleY = s;
            if (t >= 1.0)
            {
                timer.Stop();
                control.Opacity = 1;
                transform.ScaleX = 1;
                transform.ScaleY = 1;
            }
        };
        timer.Start();

        var guard = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(durationMs + 600) };
        guard.Tick += (_, _) =>
        {
            guard.Stop();
            control.Opacity = 1;
            transform.ScaleX = 1;
            transform.ScaleY = 1;
        };
        guard.Start();
    }

    private void SetProgress(double fraction)
    {
        var target = fraction * 100;
        PercentText.Text = $"{target:0}%";
        var from = InstallProgress.Value;
        _progressTimer?.Stop();
        if (from == target)
        {
            InstallProgress.Value = target;
            return;
        }
        var ease = new QuinticEaseOut();
        var sw = Stopwatch.StartNew();
        const double durationMs = 520;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _progressTimer = timer;
        timer.Tick += (_, _) =>
        {
            double t = Math.Min(1.0, sw.Elapsed.TotalMilliseconds / durationMs);
            InstallProgress.Value = from + (target - from) * ease.Ease(t);
            if (t >= 1.0)
            {
                timer.Stop();
                InstallProgress.Value = target;
            }
        };
        timer.Start();
    }

    private void AddLog(string line, bool error = false)
    {
        var tb = new TextBlock
        {
            FontSize = 12.5,
            Foreground = error ? ErrorBrush : LogTextBrush,
        };
        if (error)
        {
            tb.Text = line;
        }
        else
        {
            tb.Inlines!.Add(new Run("✓ ") { Foreground = CheckBrush });
            tb.Inlines.Add(new Run(line));
        }
        LogPanel.Children.Add(tb);
        LogScroll.ScrollToEnd();
        FadeSlideIn(tb, offset: 7, durationMs: 340);
    }

    internal void ApplyErrorTheme()
    {
        if (_errorTheme) return;
        _errorTheme = true;

        InstallProgress.Foreground = ErrorBrush;
        PercentText.Foreground = ErrorBrush;
        InstallingText.Foreground = ErrorBrush;
        StatusText.Foreground = ErrorBrush;
    }

    private async void InstallButton_Click(object? sender, RoutedEventArgs e)
    {
        InstallButton.IsEnabled = false;
        Page1.IsVisible = false;
        Page2.IsVisible = true;
        FadeSlideIn(Page2);
        StatusText.Text = Strings.InstallingStatus;

        var progress = new Progress<(double Fraction, string? Log)>(async update =>
        {
            SetProgress(update.Fraction);
            if (update.Log is not null) AddLog(update.Log);
            await Task.Delay(200);
        });

        try
        {
            await Installer.InstallAsync(
                AutoStartCheck.IsChecked == true,
                StartMenuCheck.IsChecked == true,
                progress);
            await Dispatcher.UIThread.InvokeAsync(() => { });
            Page2.IsVisible = false;
            Page3.IsVisible = true;
            PopIn(CheckCircle);
            StatusText.Text = Strings.CompleteStatus;
        }
        catch (Exception ex)
        {
            ApplyErrorTheme();
            AddLog($"{Strings.Failed}: {ex.Message}", error: true);
            StatusText.Text = Strings.ErrorStatus;
        }
    }

    private async Task RunUpdateInstallAsync()
    {
        Page1.IsVisible = false;
        Page2.IsVisible = true;
        FadeSlideIn(Page2);
        StatusText.Text = Strings.InstallingStatus;

        var progress = new Progress<(double Fraction, string? Log)>(async update =>
        {
            SetProgress(update.Fraction);
            if (update.Log is not null) AddLog(update.Log);
            await Task.Delay(120);
        });

        // 今の自動起動の選び方をそのまま引き継ぐ
        var autoStart = false;
        try
        {
            using var run = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(Paths.RunKeyPath, writable: false);
            autoStart = run?.GetValue(Paths.RunValueName) != null;
        }
        catch { }

        try
        {
            await Installer.InstallAsync(autoStart, true, progress);
            LaunchApp();
            Close();
        }
        catch (Exception ex)
        {
            ApplyErrorTheme();
            AddLog($"{Strings.Failed}: {ex.Message}", error: true);
            StatusText.Text = Strings.ErrorStatus;
            // 入れ替えに失敗しても、今の版が開けるようにする。
            // 本体が無くなっていたら、退かしておいた物を戻してから開く
            try
            {
                if (!File.Exists(Paths.AppExe) && File.Exists(Paths.AppExe + ".old"))
                    File.Move(Paths.AppExe + ".old", Paths.AppExe);
            }
            catch { }
            LaunchApp();
        }
    }

    private void LaunchApp()
    {
        try
        {
            if (File.Exists(Paths.AppExe))
                Process.Start(new ProcessStartInfo(Paths.AppExe) { UseShellExecute = true });
        }
        catch { /* launching is best-effort */ }
    }

    private void DoneButton_Click(object? sender, RoutedEventArgs e)
    {
        try
        {
            if (LaunchCheck.IsChecked == true && File.Exists(Paths.AppExe))
            {
                Process.Start(new ProcessStartInfo(Paths.AppExe) { UseShellExecute = true });
            }
        }
        catch { /* launching is best-effort */ }
        Close();
    }

    private async void UninstallButton_Click(object? sender, RoutedEventArgs e)
    {
        UninstallButton.IsEnabled = false;
        CancelButton.IsEnabled = false;
        StatusText.Text = Strings.UninstallingStatus;
        try
        {
            var done = new TaskCompletionSource();
            var progress = new Progress<string?>(_ => done.TrySetResult());
            await Installer.UninstallAsync(progress);
            await done.Task;
            await Task.Delay(400);
            Close(); // the detached cmd removes the install folder incl. uninstall.exe
        }
        catch (Exception)
        {
            ApplyErrorTheme();
            StatusText.Text = Strings.ErrorStatus;
            CancelButton.IsEnabled = true;
        }
    }
}
