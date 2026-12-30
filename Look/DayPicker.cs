using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Templates;
using Avalonia.Media;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>日付の一覧。タイムラインでは縦に、カードでは横に並べる。</summary>
internal sealed class DayPicker : ListBox
{
    private List<DayItem> _days = new();
    private bool _filling;

    protected override Type StyleKeyOverride => typeof(ListBox);

    // 見えている分だけ並べる既定の部品（VirtualizingStackPanel）は使わない。
    // パネルが画面の外にある間に並べると、出てきた後も1行のままになるため
    public DayPicker(Avalonia.Layout.Orientation orientation, Func<DayItem, Control> row)
    {
        ItemsPanel = new FuncTemplate<Panel?>(() => new StackPanel { Orientation = orientation });
        ItemTemplate = new FuncDataTemplate<DayItem>((item, _) => item == null ? null : row(item));
        AutoScrollToSelectedItem = false;
        Background = Brushes.Transparent;
        BorderThickness = default;
        AutomationProperties.SetName(this, "日付");
        SelectionChanged += (_, _) =>
        {
            if (!_filling && SelectedItem is DayItem item) Chosen?.Invoke(item.Day);
        };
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
            _filling = true;
            ItemsSource = _days;
            _filling = false;
        }
        for (var i = 0; i < days.Count; i++)
        {
            var month = i == 0 || days[i - 1].Day.Month != days[i].Day.Month || days[i - 1].Day.Year != days[i].Day.Year;
            _days[i].Set(days[i].Count, (double)days[i].Count / most, days[i].Day == day.Date, month, i == 0);
        }
        var chosen = _days.FirstOrDefault(d => d.IsShown);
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
}
