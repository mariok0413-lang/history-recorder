using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>
/// 画面右端のパネル。タイトルバーはなく、トレイアイコンで開閉する。
/// 外を押すか Esc で閉じる（固定中は外を押しても閉じない）。
/// パネルを閉じても記録は続く。
/// </summary>
public partial class MainWindow : Window
{
    private Recorder? _recorder;
    private DateTime _shownDay = DateTime.Today;
    private DispatcherTimer? _refreshTimer;
    private DispatcherTimer? _hideTimer;
    private bool _refreshQueued;
    private bool _pinned;
    private bool _allowClose;
    private List<TreeNode> _roots = new();

    public event Action? RecordingStateChanged;
    public bool IsRecording => _recorder?.IsRecording ?? false;

    private TreeView HistoryTreeEl => this.FindControl<TreeView>("HistoryTree")!;
    private TextBlock DateLabelEl => this.FindControl<TextBlock>("DateLabel")!;
    private Button RecordToggleEl => this.FindControl<Button>("RecordToggleButton")!;
    private Button PinButtonEl => this.FindControl<Button>("PinButton")!;

    public MainWindow()
    {
        AvaloniaXamlLoader.Load(this);

        this.FindControl<Button>("PrevDayButton")!.Click += (_, _) => { _shownDay = _shownDay.AddDays(-1); Reload(); };
        this.FindControl<Button>("NextDayButton")!.Click += (_, _) => { _shownDay = _shownDay.AddDays(1); Reload(); };
        this.FindControl<Button>("OpenFolderButton")!.Click += (_, _) =>
        {
            try { Process.Start(new ProcessStartInfo("explorer.exe", Store.RootDir) { UseShellExecute = true }); } catch { }
        };
        RecordToggleEl.Click += (_, _) => ToggleRecording();
        PinButtonEl.Click += (_, _) =>
        {
            _pinned = !_pinned;
            PinButtonEl.Content = _pinned ? "固定中" : "固定する";
        };

        // 外を押したら閉じる（固定中は閉じない）。
        // トレイアイコンをもう一度押した時、Deactivated が Click より先に
        // 届いて「閉じて→開く」になるのを防ぐため、0.25秒待ってから閉じる
        // （StowBoardと同じ形）。その間に開き直されたら取り消す。
        Deactivated += (_, _) =>
        {
            if (_pinned || !IsVisible) return;
            _hideTimer?.Stop();
            _hideTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
            _hideTimer.Tick += (_, _) =>
            {
                _hideTimer?.Stop();
                if (!_pinned) Hide();
            };
            _hideTimer.Start();
        };
        Activated += (_, _) => _hideTimer?.Stop();
        // Esc では固定中でも閉じる
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Hide(); };
        // トレイの「終了」以外ではウィンドウを閉じきらない
        Closing += (_, e) =>
        {
            if (!_allowClose)
            {
                e.Cancel = true;
                Hide();
            }
        };
    }

    /// <summary>起動時に1回。パネルを出さずに記録だけ始める。
    /// 実際に記録が始まったかどうかを返す（初回のお知らせの表示判定に使う）。</summary>
    public bool StartRecording()
    {
        if (_recorder != null) return _recorder.IsRecording;
        if (Clipboard == null) return false; // 取れない環境では、最初に開いた時に始める
        _recorder = new Recorder(Clipboard);
        _recorder.OnEvent += OnRecorded;
        _recorder.Start();
        Reload();
        RecordingStateChanged?.Invoke();
        return _recorder.IsRecording;
    }

    public void ToggleRecording()
    {
        if (_recorder == null)
        {
            StartRecording();
            return;
        }
        if (_recorder.IsRecording)
        {
            _recorder.Stop();
            RecordToggleEl.Content = "▶ 記録を始める";
        }
        else
        {
            _recorder.Start();
            RecordToggleEl.Content = "⏸ 記録を止める";
        }
        RecordingStateChanged?.Invoke();
    }

    public void TogglePanel()
    {
        if (IsVisible) Hide();
        else ShowPanel();
    }

    public void ShowPanel()
    {
        _hideTimer?.Stop();
        if (_recorder == null) StartRecording();
        _shownDay = DateTime.Today;
        Reload();
        PositionPanel();
        Show();
        Activate();
        FadeIn();
    }

    private void PositionPanel()
    {
        var screen = Screens.Primary;
        if (screen == null) return;
        var wa = screen.WorkingArea;
        var scaling = screen.Scaling;
        Height = Math.Max(420, wa.Height / scaling - 16);
        var widthPx = (int)Math.Round(Width * scaling);
        var heightPx = (int)Math.Round(Height * scaling);
        Position = new PixelPoint(
            wa.X + wa.Width - widthPx - 8,
            wa.Y + Math.Max(0, (wa.Height - heightPx) / 2));
    }

    /// <summary>トレイの「終了」から呼ぶ。本当に閉じる。</summary>
    public void Shutdown()
    {
        _allowClose = true;
        _recorder?.Dispose();
        Close();
    }

    private void FadeIn()
    {
        // Timer-driven fade (see v0.1.0 note: the animation clock could
        // stall on the test PC; a DispatcherTimer always completes).
        Opacity = 0;
        var ease = new Avalonia.Animation.Easings.CubicEaseOut();
        var sw = Stopwatch.StartNew();
        const double durationMs = 220;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        timer.Tick += (_, _) =>
        {
            double t = Math.Min(1.0, sw.Elapsed.TotalMilliseconds / durationMs);
            Opacity = ease.Ease(t);
            if (t >= 1.0)
            {
                timer.Stop();
                Opacity = 1;
            }
        };
        timer.Start();

        var guard = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1000) };
        guard.Tick += (_, _) => { guard.Stop(); Opacity = 1; };
        guard.Start();
    }

    private void OnRecorded(HistoryEvent ev)
    {
        Store.Append(ev);
        if (!IsVisible) return;
        if (_shownDay.Date != DateTime.Today) return;
        if (_refreshQueued) return;
        _refreshQueued = true;
        _refreshTimer ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        _refreshTimer.Tick -= OnRefreshTick;
        _refreshTimer.Tick += OnRefreshTick;
        _refreshTimer.Start();
    }

    private void OnRefreshTick(object? sender, EventArgs e)
    {
        _refreshTimer?.Stop();
        _refreshQueued = false;
        Reload();
    }

    private void Reload()
    {
        DateLabelEl.Text = $"{_shownDay:yyyy/MM/dd}";
        var events = Store.LoadDay(_shownDay);
        _roots = TreeBuilder.Build(events);
        HistoryTreeEl.ItemsSource = _roots;
        AdjustWidth();
    }

    // 横スクロールは出さない。その代わり、階層の深さと文字の長さに合わせて
    // パネルの幅を広げる（最小600、最大でも画面の作業領域の92%まで）。
    private void AdjustWidth()
    {
        const double minWidth = 600;
        var screen = Screens.ScreenFromWindow(this) ?? Screens.Primary;
        var maxWidth = minWidth;
        if (screen != null)
            maxWidth = Math.Max(minWidth, Math.Min(1200, screen.WorkingArea.Width / screen.Scaling * 0.92));
        var target = Math.Clamp(MeasureNodes(_roots, 0) + 56, minWidth, maxWidth);
        if (Math.Abs(Width - target) < 0.5) return;
        Width = target;
        if (IsVisible) PositionPanel();
    }

    private double MeasureNodes(IEnumerable<TreeNode> nodes, int depth)
    {
        var max = 0.0;
        foreach (var node in nodes)
        {
            var w = depth * 20.0 + MeasureText(node);
            if (node is EventDetailNode { HasImage: true }) w = Math.Max(w, depth * 20.0 + 480);
            max = Math.Max(max, w);
            if (node.Children.Count > 0)
                max = Math.Max(max, MeasureNodes(node.Children, depth + 1));
        }
        return max;
    }

    private static double MeasureText(TreeNode node)
    {
        var (size, weight) = node switch
        {
            MinuteNode => (14.0, FontWeight.Bold),
            AppNode => (14.0, FontWeight.SemiBold),
            _ => (14.0, FontWeight.Normal),
        };
        var ft = new FormattedText(node.Title, CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
            new Typeface(Typeface.Default.FontFamily, FontStyle.Normal, weight), size, Brushes.Black);
        return ft.Width + 28; // 開閉の印と余白ぶん
    }
}
