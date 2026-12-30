using Avalonia;
using Avalonia.Automation;
using Avalonia.Collections;
using Avalonia.Controls;
using Avalonia.Controls.Templates;
using Avalonia.Media;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>日付の一覧。タイムラインでは縦に、カードでは横に並べる。</summary>
internal sealed class DayPicker : ListBox
{
    /// <summary>一度に足す日数。何年分もあると並べるのに時間がかかるので、送ったら続きを足す</summary>
    private const int Batch = 60;

    private List<DayItem> _days = new();
    private readonly AvaloniaList<DayItem> _listed = new();
    private int _limit = Batch;
    private bool _filling;

    protected override Type StyleKeyOverride => typeof(ListBox);

    // 見えている分だけ並べる既定の部品（VirtualizingStackPanel）は使わない。
    // パネルが画面の外にある間に並べると、出てきた後も1行のままになるため
    public DayPicker(Avalonia.Layout.Orientation orientation, Func<DayItem, Control> row)
    {
        ItemsPanel = new FuncTemplate<Panel?>(() => new StackPanel { Orientation = orientation });
        ItemTemplate = new FuncDataTemplate<DayItem>((item, _) => item == null ? null : row(item));
        ItemsSource = _listed;
        AutoScrollToSelectedItem = false;
        Background = Brushes.Transparent;
        BorderThickness = default;
        AutomationProperties.SetName(this, "日付");
        SelectionChanged += (_, _) =>
        {
            if (!_filling && SelectedItem is DayItem item) Chosen?.Invoke(item.Day);
        };
        AddHandler(ScrollViewer.ScrollChangedEvent, (_, _) =>
        {
            if (_listed.Count >= _days.Count || Scroll is not { } s) return;
            if (s.Offset.X + s.Viewport.Width * 2 < s.Extent.Width || s.Offset.Y + s.Viewport.Height * 2 < s.Extent.Height) return;
            _limit = _listed.Count + Batch;
            Fill();
        });
        ActualThemeVariantChanged += (_, _) =>
        {
            foreach (var day in _days) day.Refresh();
        };
    }

    public event Action<DateTime>? Chosen;

    public void Show(IReadOnlyList<DayCount> days, DateTime day)
    {
        var most = Math.Max(1, days.Count == 0 ? 0 : days.Max(d => d.Count));
        if (!_days.Select(d => d.Day).SequenceEqual(days.Select(d => d.Day)))
        {
            var known = _days.ToDictionary(d => d.Day);
            _days = days.Select(d => known.TryGetValue(d.Day, out var old) ? old : new DayItem(d.Day)).ToList();
        }
        for (var i = 0; i < days.Count; i++)
        {
            var month = i == 0 || days[i - 1].Day.Month != days[i].Day.Month || days[i - 1].Day.Year != days[i].Day.Year;
            _days[i].Set(days[i].Count, (double)days[i].Count / most, days[i].Day == day.Date, month, i == 0);
        }
        var chosen = _days.FirstOrDefault(d => d.IsShown);
        if (chosen != null) _limit = Math.Max(_limit, _days.IndexOf(chosen) + 20); // 選んだ日付は必ず出しておく
        Fill();
        if (Equals(SelectedItem, chosen)) return;
        _filling = true;
        SelectedItem = chosen;
        _filling = false;
        // 並べ終わってから、選んだ日付が見える所まで送る
        Dispatcher.UIThread.Post(() =>
        {
            if (SelectedItem is DayItem item) ScrollIntoView(item);
        }, DispatcherPriority.Background);
    }

    /// <summary>表示中の日付から、タブをいくつか進んだ所の日付。端なら null。</summary>
    public DateTime? Beside(int step)
    {
        var at = _days.FindIndex(d => d.IsShown) + step;
        return _days.Any(d => d.IsShown) && at >= 0 && at < _days.Count ? _days[at].Day : null;
    }

    private void Fill()
    {
        var wanted = _days.Take(_limit).ToList();
        var same = _listed.Count <= wanted.Count && _listed.SequenceEqual(wanted.Take(_listed.Count));
        if (same && _listed.Count == wanted.Count) return;
        _filling = true;
        if (!same) _listed.Clear();
        _listed.AddRange(wanted.Skip(_listed.Count));
        _filling = false;
    }
}
