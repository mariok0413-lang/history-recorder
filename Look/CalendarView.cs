using System.Globalization;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>上のカレンダーで日付を選び、下でその日の記録を見る画面（Mac版の HistoryCalendarView と同じ仕様）。
/// 境目をドラッグすると、上下の広さを変えられる。</summary>
public sealed class CalendarView : UserControl
{
    /// <summary>一度に作る行の数。下まで送ったら、続きを足す</summary>
    private const int Batch = 60;

    private readonly Grid _rows = new() { RowDefinitions = new RowDefinitions($"{CalendarMonth.UsualHeight},*") };
    private readonly TextBlock _title = new() { FontSize = 15, FontWeight = FontWeight.SemiBold, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(3, 0) };
    private readonly TextBlock _total = new() { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(7, 0, 0, 0) };
    private readonly Button _previous, _next;
    private readonly MonthGrid _month = new();
    private readonly UniformGrid _week = new() { Rows = 1, Margin = new Thickness(0, -2, 0, 2) };
    private readonly TextBlock _day = new() { FontWeight = FontWeight.SemiBold }, _count = new() { HorizontalAlignment = HorizontalAlignment.Right };
    private readonly StackPanel _list = new() { Margin = new Thickness(12, 0, 12, 16) };
    private readonly ScrollViewer _scroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
    private readonly TextBlock _empty = new() { FontSize = 15, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly HashSet<string> _zoomed = new(), _whole = new();
    private readonly HashSet<int> _opened = new();
    private readonly TranslateTransform _shift = new();
    private readonly Motion _slide;
    private Dictionary<int, RecordRow> _views = new();
    private List<(HistoryEvent Event, int Id)> _records = new();
    private IReadOnlyList<DayCount> _days = Array.Empty<DayCount>();
    private int _shown = Batch, _side = 1;
    private DateTime _selected;
    private DateTime _first;
    private double? _grab;

    public CalendarView()
    {
        Button Step(string name, double angle, int by)
        {
            var button = new Button { Content = new Chevron { StartAngle = angle }, Classes = { "plain" } };
            ToolTip.SetTip(button, name);
            AutomationProperties.SetName(button, name);
            button.Click += (_, _) => Move(_first.AddMonths(by));
            return button;
        }
        (_previous, _next) = (Step("前の月", 180, -1), Step("次の月", 0, 1));
        var today = new Button { Content = "今日", Classes = { "plain" } };
        today.Click += (_, _) =>
        {
            Move(CalendarMonth.Start(DateTime.Today));
            if (_selected != DateTime.Today) DayChosen?.Invoke(DateTime.Today);
        };
        var head = new DockPanel();
        DockPanel.SetDock(today, Dock.Right);
        head.Children.Add(today);
        head.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Children = { _previous, _title, _next, _total } });

        _month.Chosen += day => DayChosen?.Invoke(day);
        _month.RenderTransform = _shift;
        _slide = new Motion(this, 1, at =>
        {
            _shift.X = 60 * _side * (1 - at);
            _month.Opacity = Math.Clamp(at, 0, 1);
        });
        var top = new DockPanel { Margin = new Thickness(12, 3, 12, 8), ClipToBounds = true };
        DockPanel.SetDock(head, Dock.Top);
        DockPanel.SetDock(_week, Dock.Top);
        top.Children.AddRange(new Control[] { head, _week, _month });

        var line = new Border { Height = 1, VerticalAlignment = VerticalAlignment.Bottom };
        line.Bind(Border.BackgroundProperty, this.GetResourceObservable("LineBrush"));
        foreach (var text in new[] { _total, _count, _empty }) text.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable("SecondaryBrush"));

        _scroll.Content = _list;
        _scroll.ScrollChanged += (_, _) =>
        {
            if (_shown >= _records.Count || _scroll.Offset.Y + _scroll.Viewport.Height * 2 < _scroll.Extent.Height) return;
            _shown += Batch;
            Fill();
        };
        var bottom = new DockPanel();
        var name = new Panel { Margin = new Thickness(18, 11, 18, 5), Children = { _day, _count } };
        DockPanel.SetDock(name, Dock.Top);
        bottom.Children.AddRange(new Control[] { name, new Panel { ClipToBounds = true, Children = { _scroll, _empty } } });
        Grid.SetRow(bottom, 1);
        _rows.Children.AddRange(new Control[] { top, line, bottom, Handle() });
        _rows.SizeChanged += (_, _) => Fit();
        Content = _rows;
        ActualThemeVariantChanged += (_, _) =>
        {
            _views.Clear();
            ShowMonth();
            Fill();
        };
    }

    public event Action<DateTime>? DayChosen;

    internal void Show(IReadOnlyList<DayCount> days, IReadOnlyList<HistoryEvent> events, TreeBuildOptions filter, DateTime day, string empty)
    {
        _days = days;
        if (_selected != day.Date)
        {
            _selected = day.Date;
            _shown = Batch;
            _views.Clear();
            foreach (var set in new[] { _zoomed, _whole }) set.Clear();
            _opened.Clear();
            _scroll.Offset = default; // 日付を変えたら、一番上から見せる
            Move(CalendarMonth.Start(day)); // 上の矢印で日付を変えた時も、その月を出す
        }
        ShowMonth();
        _records = CalendarMonth.Records(events, filter);
        _day.Text = $"{day.Month}月{day.Day}日（{DayRow.Weekday(day)}）";
        _count.Text = _records.Count == 0 ? "記録なし" : $"{_records.Count:#,0}件";
        _empty.Text = empty;
        _empty.IsVisible = _records.Count == 0;
        Fill();
    }

    // ---------- 月 ----------
    private void Move(DateTime month)
    {
        if (month == _first) return;
        var moved = _first != default;
        _side = month > _first ? 1 : -1;
        _first = month;
        ShowMonth();
        if (!moved) return;
        _slide.Jump(0);
        _slide.To(1, Spring.Standard);
    }

    private void ShowMonth()
    {
        if (_first == default) return;
        var month = new CalendarMonth(_first, _days, DateTime.Now);
        var (first, last) = CalendarMonth.Range(_days, DateTime.Now);
        _title.Text = $"{_first.Year}年{_first.Month}月";
        _total.Text = $"{month.Total:#,0}件";
        (_previous.IsEnabled, _next.IsEnabled) = (_first > first, _first < last);
        _month.Show(month, _selected);
        _week.Children.Clear();
        for (var i = 0; i < 7; i++)
            _week.Children.Add(new TextBlock { Text = "日月火水木金土"[i].ToString(), FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center, Foreground = WeekBrush(i) ?? Palette.Secondary });
    }

    /// <summary>日曜と土曜の色</summary>
    internal static IBrush? WeekBrush(int weekday)
    {
        if (App.IsContrast || weekday is not (0 or 6)) return null;
        var dark = Application.Current?.ActualThemeVariant == Avalonia.Styling.ThemeVariant.Dark;
        return Brush.Parse(weekday == 0 ? dark ? "#FF7D95" : "#C4183C" : dark ? "#6DB4FF" : "#0066CC");
    }

    // ---------- 記録 ----------
    /// <summary>変わっていない行は、作り直さずにそのまま使う。</summary>
    private void Fill()
    {
        var next = new Dictionary<int, RecordRow>();
        var wanted = new List<Control>();
        var hour = -1;
        foreach (var (ev, id) in _records.Take(_shown))
        {
            if (ev.Time.Hour != hour)
            {
                hour = ev.Time.Hour;
                wanted.Add(_list.Children.OfType<TextBlock>().FirstOrDefault(t => Equals(t.Tag, hour))
                    ?? new TextBlock { Tag = hour, Text = $"{hour}時台", FontSize = 13, Margin = new Thickness(6, 8, 6, 2) });
                ((TextBlock)wanted[^1]).Foreground = Palette.Secondary;
            }
            next[id] = _views.TryGetValue(id, out var old) ? old : new RecordRow(ev, id, _opened, _zoomed, _whole);
            wanted.Add(next[id]);
        }
        _views = next;
        if (_list.Children.SequenceEqual(wanted)) return;
        // 続きを足すだけの時は、今ある物を外さない
        if (_list.Children.Count < wanted.Count && _list.Children.SequenceEqual(wanted.Take(_list.Children.Count)))
        {
            _list.Children.AddRange(wanted.Skip(_list.Children.Count));
            return;
        }
        _list.Children.Clear();
        _list.Children.AddRange(wanted);
    }

    // ---------- 上下の広さ ----------
    /// <summary>カレンダーと記録の間のつまみ。ドラッグで高さを変え、ダブルクリックで元に戻す。</summary>
    private WidthHandle Handle()
    {
        var handle = new WidthHandle(isRow: true) { Height = 12, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, -6), ZIndex = 1 };
        AutomationProperties.SetName(handle, "カレンダーの高さ");
        ToolTip.SetTip(handle, "ドラッグで高さを変更、ダブルクリックで元の高さに戻す");
        handle.PointerPressed += (_, e) =>
        {
            if (!e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) return;
            if (e.ClickCount == 2)
            {
                _grab = null;
                AppSettings.SetCalendarHeight(0);
                Fit();
                return;
            }
            _grab = e.GetPosition(_rows).Y - Now;
            e.Pointer.Capture(handle);
        };
        handle.PointerMoved += (_, e) =>
        {
            if (_grab is { } grab) Set(e.GetPosition(_rows).Y - grab);
        };
        void End()
        {
            if (_grab == null) return;
            _grab = null;
            if (AppSettings.CalendarHeight > 0 || Math.Abs(Now - CalendarMonth.UsualHeight) > 0.5) AppSettings.SetCalendarHeight(Now);
        }
        handle.PointerReleased += (_, _) => End();
        handle.PointerCaptureLost += (_, _) => End();
        handle.Stepped += step =>
        {
            Set(Now - step / 2);
            AppSettings.SetCalendarHeight(Now);
        };
        return handle;
    }

    private double Now => _rows.RowDefinitions[0].Height.Value;

    private void Fit() => Set(AppSettings.CalendarHeight);

    private void Set(double height)
    {
        if (_rows.Bounds.Height <= 0) return;
        var next = new GridLength(Math.Round(CalendarMonth.Height(height, _rows.Bounds.Height)));
        if (_rows.RowDefinitions[0].Height != next) _rows.RowDefinitions[0].Height = next;
    }
}

/// <summary>1か月分の日付。高さに合わせて、マスの大きさを変える。</summary>
internal sealed class MonthGrid : Panel
{
    private const double Gap = 4;
    /// <summary>Windows の文字は行が高いので、低い時は縦の隙間を詰めて、文字が切れないようにする</summary>
    private static double Between(double height) => height < 150 ? 1 : Gap;
    private readonly List<DayCell> _cells = new();
    private CalendarMonth? _month;

    public event Action<DateTime>? Chosen;

    public void Show(CalendarMonth month, DateTime selected)
    {
        if (_month?.First != month.First)
        {
            _cells.Clear();
            Children.Clear();
            foreach (var _ in month.Days)
            {
                var cell = new DayCell();
                cell.Click += (_, _) => Chosen?.Invoke(cell.Day.Day);
                _cells.Add(cell);
            }
            Children.AddRange(_cells);
        }
        _month = month;
        for (var i = 0; i < _cells.Count; i++) _cells[i].Show(month.Days[i], (month.Blanks + i) % 7, month.Days[i].Day == selected.Date);
        InvalidateMeasure();
    }

    private Size Cell(Size all) => _month is not { } month ? default
        : new Size(Math.Max(1, (all.Width - Gap * 6) / 7), Math.Max(1, (all.Height - Between(all.Height) * (month.Weeks - 1)) / month.Weeks));

    protected override Size MeasureOverride(Size available)
    {
        var size = new Size(double.IsFinite(available.Width) ? available.Width : 400, double.IsFinite(available.Height) ? available.Height : 220);
        foreach (var cell in _cells) cell.Measure(Cell(size));
        return size;
    }

    protected override Size ArrangeOverride(Size size)
    {
        var cell = Cell(size);
        for (var i = 0; i < _cells.Count; i++)
        {
            var at = (_month?.Blanks ?? 0) + i;
            _cells[i].SetLow(cell.Height < 34);
            _cells[i].Arrange(new Rect(at % 7 * (cell.Width + Gap), at / 7 * (cell.Height + Between(size.Height)), cell.Width, cell.Height));
        }
        return size;
    }
}

/// <summary>カレンダーの1日分のマス</summary>
internal sealed class DayCell : Button
{
    private readonly TextBlock _number = new() { FontSize = 14, FontWeight = FontWeight.SemiBold };
    private readonly TextBlock _count = new() { FontSize = 11, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _today = new() { CornerRadius = new CornerRadius(9), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel _words = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _back = new(), _edge = new() { IsHitTestVisible = false };
    private bool _selected, _low;

    protected override Type StyleKeyOverride => typeof(Button);
    public CalendarDay Day { get; private set; } = new(default, 0, 0, false);

    public DayCell()
    {
        Classes.Add("day");
        _today.Child = _number;
        _words.Children.AddRange(new Control[] { _today, _count });
        // 枠は上に重ねる。中に入れると、その分だけ文字の場所が狭くなる
        Content = new Panel { Children = { _back, _words, _edge } };
        PointerEntered += (_, _) => Paint();
        PointerExited += (_, _) => Paint();
        GotFocus += (_, _) => Paint();
        LostFocus += (_, _) => Paint();
    }

    public void Show(CalendarDay day, int weekday, bool selected)
    {
        (Day, _selected, IsEnabled) = (day, selected, day.CanChoose);
        var isToday = day.Day == DateTime.Today;
        _number.Text = day.Day.Day.ToString(CultureInfo.InvariantCulture);
        _number.Foreground = isToday ? Palette.Get("PanelBrush") : day.CanChoose ? CalendarView.WeekBrush(weekday) ?? Palette.Text : Palette.Secondary;
        _today.Background = isToday ? Palette.Danger : null;
        _today.Padding = new Thickness(isToday ? 6 : 0, 0);
        _count.Foreground = day.Count == 0 ? Palette.Secondary : Palette.Text;
        Words();
        Paint();
        AutomationProperties.SetName(this, $"カレンダー {day.Day.Month}月{day.Day.Day}日、{(day.Count == 0 ? "記録なし" : $"{day.Count}件")}{(selected ? "、選択中" : "")}");
    }

    /// <summary>低くした時は、日付と件数を横に並べる。</summary>
    public void SetLow(bool low)
    {
        if (_low == low) return;
        _low = low;
        // 並べている最中に形を変えると、並べ直しが終わらないことがあるので、終わってから変える
        Avalonia.Threading.Dispatcher.UIThread.Post(Words);
    }

    private void Words()
    {
        _words.Orientation = _low ? Orientation.Horizontal : Orientation.Vertical;
        _words.Spacing = _low ? 3 : 0;
        (_number.FontSize, _number.LineHeight) = _low ? (11, 13) : (14, 18);
        (_count.FontSize, _count.LineHeight) = _low ? (10, 13) : (11, 14);
        _count.Text = Day.Count == 0 ? "−" : _low ? $"{Day.Count}" : $"{Day.Count:#,0}件";
    }

    private void Paint()
    {
        var accent = (MainWindow.AccentBrush() as ISolidColorBrush)?.Color ?? Colors.SteelBlue;
        _back.CornerRadius = _edge.CornerRadius = new CornerRadius(App.IsContrast ? 4 : 9);
        _back.Background = Day.Level == 0 ? Brushes.Transparent : new SolidColorBrush(accent, Day.Level * (App.IsContrast ? 0.07 : 0.11));
        _edge.BorderThickness = new Thickness(_selected ? 2 : 1);
        _edge.BorderBrush = _selected ? Palette.Text : IsPointerOver || IsKeyboardFocusWithin ? Palette.Get("GuideBrush") : Brushes.Transparent;
    }
}

/// <summary>その日の記録の1行。クリックすると、下に詳細が開く。</summary>
internal sealed class RecordRow : StackPanel
{
    public RecordRow(HistoryEvent ev, int id, HashSet<int> opened, HashSet<string> zoomed, HashSet<string> whole)
    {
        var text = ev.Kind == EventKind.AppSwitch ? ev.WindowTitle : EventText.Listed(ev, EventText.Content(ev)).Title;
        var title = text.Trim().Replace("\r\n", "\n").Split('\n')[0];
        if (title.Length == 0) title = ev.AppName;
        if (title.Length > 300) title = title[..300];
        var icon = KindLook.Icon(ev.Kind);
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        var tint = (KindLook.Brush(ev.Kind) as ISolidColorBrush)?.Color ?? Colors.Gray;
        var round = new Border { Width = 30, Height = 30, CornerRadius = new CornerRadius(15), Background = new SolidColorBrush(tint, 0.15), Child = icon, Margin = new Thickness(0, 0, 10, 0) };
        var chevron = new Chevron { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0), IsOpen = opened.Contains(id) };
        var time = new TextBlock { Text = $"{ev.Time:HH:mm}", FontSize = 13, Foreground = Palette.Secondary, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0) };
        var words = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Center,
            Children =
            {
                new TextBlock { Text = title, FontWeight = FontWeight.Medium, Foreground = Palette.Text, TextTrimming = TextTrimming.CharacterEllipsis },
                new TextBlock { Text = $"{KindLook.Label(ev.Kind)}　{EventText.Route(ev) ?? ev.AppName}", FontSize = 12, Foreground = Palette.Secondary, TextTrimming = TextTrimming.CharacterEllipsis }
            }
        };
        var row = new DockPanel { Margin = new Thickness(6, 5) };
        DockPanel.SetDock(round, Dock.Left);
        DockPanel.SetDock(chevron, Dock.Right);
        DockPanel.SetDock(time, Dock.Right);
        row.Children.AddRange(new Control[] { round, chevron, time, words });

        var button = new Button { Content = row, Classes = { "card" } };
        var details = new Fold();
        void Open(bool open)
        {
            if (open && details.Child == null) // 開くまでは作らない
                details.Child = new MemberView(new MemberNode { Event = ev, WindowText = ev.WindowTitle }, $"{id}", zoomed, whole) { Margin = new Thickness(46, 2, 8, 9) };
            details.IsOpen = chevron.IsOpen = open;
            ToolTip.SetTip(button, open ? "詳細を閉じる" : "詳細を表示");
            AutomationProperties.SetName(button, $"{KindLook.Label(ev.Kind)} {ev.Time:HH:mm} {title}、{(open ? "開いています" : "閉じています")}");
        }
        button.Click += (_, _) =>
        {
            if (!opened.Remove(id)) opened.Add(id);
            Open(opened.Contains(id));
        };
        Open(opened.Contains(id));
        Children.AddRange(new Control[] { new Border { CornerRadius = new CornerRadius(App.IsContrast ? 4 : 9), ClipToBounds = true, Child = button }, details });
    }
}
