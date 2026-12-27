using System.Diagnostics;
using Avalonia;
using Avalonia.Animation;
using Avalonia.Controls;
using Avalonia.Markup.Xaml;
using Avalonia.Styling;
using Avalonia.Threading;

namespace HistoryRecorder;

public partial class MainWindow : Window
{
    private Recorder? _recorder;
    private DateTime _shownDay = DateTime.Today;
    private DispatcherTimer? _refreshTimer;
    private bool _refreshQueued;

    private TreeView HistoryTreeEl => this.FindControl<TreeView>("HistoryTree")!;
    private TextBlock DateLabelEl => this.FindControl<TextBlock>("DateLabel")!;
    private Button RecordToggleEl => this.FindControl<Button>("RecordToggleButton")!;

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

        Opened += (_, _) =>
        {
            FadeIn();
            if (Clipboard != null)
            {
                _recorder = new Recorder(Clipboard);
                _recorder.OnEvent += OnRecorded;
                _recorder.Start();
            }
            Reload();
        };
        Closed += (_, _) => _recorder?.Dispose();
    }

    private void FadeIn()
    {
        // Timer-driven fade. The previous version used an Avalonia
        // Animation starting from Opacity = 0; on the test PC the
        // animation clock never advanced, so the window stayed
        // transparent forever (frame only, no content). A
        // DispatcherTimer runs on the UI thread independently of the
        // animation clock, and the guard timer guarantees the window
        // always ends up fully visible.
        Opacity = 0;
        var ease = new Avalonia.Animation.Easings.CubicEaseOut();
        var sw = Stopwatch.StartNew();
        const double durationMs = 380;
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

    private void ToggleRecording()
    {
        if (_recorder == null) return;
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
    }

    private void OnRecorded(HistoryEvent ev)
    {
        Store.Append(ev);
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
        HistoryTreeEl.ItemsSource = TreeBuilder.Build(events);
    }
}
