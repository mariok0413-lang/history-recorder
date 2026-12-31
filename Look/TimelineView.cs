using System.Globalization;
using Avalonia;
using Avalonia.Animation;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>左で日付を選び、右でその日の記録の量を時刻順の棒で見る画面（Mac版の HistoryTimelineView と同じ仕様）。</summary>
public sealed class TimelineView : UserControl
{
    private const double ListWidth = 148, Gap = 16;

    private readonly DayPicker _list = new(Orientation.Vertical, item => new DayRow(item)) { Padding = new Thickness(8) };
    private readonly SlotGraph _graph = new();
    private readonly CardLayer _cards = new();
    private readonly TextBlock _title = new() { FontSize = 16, FontWeight = FontWeight.Bold };
    private readonly TextBlock _total = new() { VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Right };
    private readonly WrapPanel _legend = new() { Margin = new Thickness(0, 7, 0, 8) };
    private readonly Grid _columns = new();
    private double? _grab;
    private int? _pinned;

    public TimelineView()
    {
        ScrollViewer.SetHorizontalScrollBarVisibility(_list, ScrollBarVisibility.Disabled);
        _list.Chosen += day => DayChosen?.Invoke(day);
        var line = new Border { Width = 1, HorizontalAlignment = HorizontalAlignment.Right };
        line.Bind(Border.BackgroundProperty, this.GetResourceObservable("LineBrush"));
        _total.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable("SecondaryBrush"));

        var head = new Panel { Children = { _title, _total } };
        var right = new DockPanel { Margin = new Thickness(Gap, 12, Gap, 14) };
        DockPanel.SetDock(head, Dock.Top);
        DockPanel.SetDock(_legend, Dock.Top);
        right.Children.AddRange(new Control[] { head, _legend, _graph });
        _columns.ColumnDefinitions = new ColumnDefinitions($"{ListWidth},*");
        Grid.SetColumn(right, 1);
        _columns.Children.AddRange(new Control[] { _list, line, right, Handle() });
        _columns.SizeChanged += (_, _) => FitList();
        Content = new Panel { Children = { _columns, _cards } };

        _graph.HoverChanged += ShowCard;
        _graph.Pressed += i => Pin(i is { } at && _graph.Slots[at].Count > 0 ? _graph.Slots[at].Start : null);
        _graph.LayoutUpdated += (_, _) => PlaceCard();
        ActualThemeVariantChanged += (_, _) =>
        {
            FillLegend();
            _graph.InvalidateVisual();
            _shown = null;
            ShowCard();
        };
        FillLegend();
    }

    // ---------- 日付の一覧の幅 ----------
    /// <summary>日付の一覧とグラフの間のつまみ。ドラッグで幅を変え、ダブルクリックで元に戻す。</summary>
    private WidthHandle Handle()
    {
        var handle = new WidthHandle { Width = 12, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, -6, 0), ZIndex = 1 };
        AutomationProperties.SetName(handle, "日付の一覧の幅");
        ToolTip.SetTip(handle, "ドラッグで幅を変更、ダブルクリックで元の幅に戻す");
        handle.PointerPressed += (_, e) =>
        {
            if (!e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) return;
            if (e.ClickCount == 2)
            {
                _grab = null;
                AppSettings.SetDayListWidth(0);
                FitList();
                return;
            }
            _grab = e.GetPosition(_columns).X - _columns.ColumnDefinitions[0].Width.Value;
            e.Pointer.Capture(handle);
        };
        handle.PointerMoved += (_, e) =>
        {
            if (_grab is { } grab) SetList(e.GetPosition(_columns).X - grab);
        };
        void End()
        {
            if (_grab == null) return;
            _grab = null;
            var width = _columns.ColumnDefinitions[0].Width.Value;
            if (AppSettings.DayListWidth > 0 || Math.Abs(width - ListWidth) > 0.5) AppSettings.SetDayListWidth(width);
        }
        handle.PointerReleased += (_, _) => End();
        handle.PointerCaptureLost += (_, _) => End();
        handle.Stepped += step =>
        {
            SetList(_columns.ColumnDefinitions[0].Width.Value - step / 2);
            AppSettings.SetDayListWidth(_columns.ColumnDefinitions[0].Width.Value);
        };
        return handle;
    }

    private void FitList() => SetList(AppSettings.DayListWidth > 0 ? AppSettings.DayListWidth : ListWidth);

    /// <summary>グラフが狭くなりすぎない所で止める。</summary>
    private void SetList(double width)
    {
        var most = Math.Max(140, Math.Min(360, _columns.Bounds.Width - 240));
        var next = new GridLength(Math.Round(Math.Clamp(width, 140, most)));
        if (_columns.ColumnDefinitions[0].Width != next) _columns.ColumnDefinitions[0].Width = next;
    }

    public event Action<DateTime>? DayChosen;
    /// <summary>「ツリーで表示」を押した時。渡すのは、その時間の一番新しい記録</summary>
    public event Action<HistoryEvent>? TreeAsked;

    public void Show(IReadOnlyList<DayCount> days, IReadOnlyList<TimeSlot> slots, DateTime day)
    {
        _list.Show(days, day);
        var moved = _graph.Day != day.Date;
        _title.Text = $"{day.ToString("M/d", CultureInfo.InvariantCulture)}（{DayRow.Weekday(day)}）";
        var total = slots.Sum(s => s.Count);
        _total.Text = total == 0 ? "記録なし" : $"{total:#,0}件";
        _graph.Show(slots, day.Date);
        if (moved || _pinned is { } pin && !slots.Any(s => s.Start == pin && s.Count > 0)) _pinned = null;
        _graph.PinnedIndex = IndexOf(_pinned);
        _shown = null;
        ShowCard();
    }

    /// <summary>固定した詳細を閉じる。開いていなければ false</summary>
    public bool Unpin()
    {
        if (_pinned == null) return false;
        Pin(null);
        return true;
    }

    private int? IndexOf(int? start)
    {
        if (start == null) return null;
        for (var i = 0; i < _graph.Slots.Count; i++) if (_graph.Slots[i].Start == start) return i;
        return null;
    }

    private void Pin(int? start)
    {
        _pinned = start;
        _graph.PinnedIndex = IndexOf(start);
        _shown = null;
        ShowCard();
    }

    // ---------- 10分間の中身 ----------
    /// <summary>今出している詳細（棒の番号と、固定しているか）</summary>
    private (int Index, bool Pinned)? _shown;

    private void ShowCard()
    {
        var index = _graph.ShownIndex;
        if (index is not { } i)
        {
            _shown = null;
            _cards.Set(null);
            return;
        }
        var next = (i, _pinned != null);
        if (_shown == next) return;
        _shown = next;
        var slot = _graph.Slots[i];
        _cards.IsHitTestVisible = _pinned != null;
        _cards.Set(new SlotCard(slot, _pinned != null, _graph.Bounds.Height, () => Pin(null), () => TreeAsked?.Invoke(slot.Events[0])));
        PlaceCard();
    }

    /// <summary>棒を隠さないよう、左側の日付の一覧にかかる位置に出す。</summary>
    private void PlaceCard()
    {
        if (_shown is not { } shown || _graph.TranslatePoint(default, _cards) is not { } at) return;
        var size = _graph.Bounds.Size;
        var right = size.Width - _graph.Reach - 22;
        _cards.Place(new Rect(at, size), at.X + right, Math.Min(at.X + right - 7, 330), at.Y + (shown.Index + 0.5) * _graph.RowHeight);
    }

    private void FillLegend()
    {
        _legend.Children.Clear();
        foreach (var kind in Timeline.Kinds)
        {
            var label = new TextBlock { Text = KindLook.Label(kind), FontSize = 11, Foreground = Palette.Secondary, VerticalAlignment = VerticalAlignment.Center };
            _legend.Children.Add(new StackPanel
            {
                Orientation = Orientation.Horizontal, Spacing = 4, Margin = new Thickness(0, 0, 11, 2),
                Children = { new Border { Width = 9, Height = 9, CornerRadius = new CornerRadius(2), Background = KindLook.Brush(kind) }, label }
            });
        }
    }
}

/// <summary>操作の種類ごとの、名前・色・絵</summary>
internal static class KindLook
{
    public static string Label(EventKind kind) => kind == EventKind.AppSwitch ? "アクティブ" : new HistoryEvent { Kind = kind }.KindLabel;
    public static IBrush Brush(EventKind kind) => kind == EventKind.AppSwitch ? Palette.Get("ActiveBrush") : OpVisuals.Brush(kind);

    public static Control Icon(EventKind kind)
    {
        if (kind == EventKind.AppSwitch) return new ActiveIcon { VerticalAlignment = VerticalAlignment.Center };
        var icon = new TextBlock { Text = OpVisuals.Icon(kind), Foreground = Brush(kind), FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
        icon.Classes.Add("icon");
        return icon;
    }
}

// ---------- 日付の一覧 ----------

/// <summary>日付の一覧の1行の中身。件数が増えた時は、行を作り直さずに中身だけを変える。</summary>
internal sealed class DayItem(DateTime day)
{
    public DateTime Day { get; } = day;
    public int Count { get; private set; }
    public double Share { get; private set; }
    public bool IsShown { get; private set; }
    public bool HasMonth { get; private set; }
    public bool IsFirst { get; private set; }
    public event Action? Changed;

    public void Set(int count, double share, bool shown, bool month, bool first)
    {
        if ((count, share, shown, month, first) == (Count, Share, IsShown, HasMonth, IsFirst)) return;
        (Count, Share, IsShown, HasMonth, IsFirst) = (count, share, shown, month, first);
        Changed?.Invoke();
    }

    public void Refresh() => Changed?.Invoke();
    // 読み上げと、画面の自動の確認で使う名前
    public override string ToString() => $"{Day.Month}月{Day.Day}日、{(Count == 0 ? "記録なし" : $"{Count}件")}";
}

internal sealed class DayRow : Decorator
{
    private readonly DayItem _item;
    private readonly TextBlock _month = new() { FontSize = 13 };
    private readonly TextBlock _day = new() { FontWeight = FontWeight.SemiBold }, _week = new() { FontSize = 13, Margin = new Thickness(5, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _count = new() { FontSize = 13, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
    private readonly Border _back = new() { CornerRadius = new CornerRadius(8), Padding = new Thickness(8, 5, 8, 7) };
    private readonly ShareBar _bar = new() { Height = 4, Margin = new Thickness(0, 5, 0, 0) };

    public DayRow(DayItem item)
    {
        _item = item;
        _back.Transitions = new Transitions { new BrushTransition { Property = Border.BackgroundProperty, Duration = TimeSpan.FromMilliseconds(140) } };
        _back.Child = new StackPanel
        {
            Children =
            {
                new Panel { Children = { new StackPanel { Orientation = Orientation.Horizontal, Children = { _day, _week } }, _count } },
                _bar
            }
        };
        _back.PointerEntered += (_, _) => Paint();
        _back.PointerExited += (_, _) => Paint();
        Child = new StackPanel { Children = { _month, _back } };
        Fill();
    }

    public static string Weekday(DateTime day) => "日月火水木金土"[(int)day.DayOfWeek].ToString();

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _item.Changed += Fill;
        Fill();
        if (Parent is Visual) for (Visual? v = this; v != null; v = Avalonia.VisualTree.VisualExtensions.GetVisualParent(v))
            if (v is ListBoxItem box) { AutomationProperties.SetName(box, _item.ToString()); break; }
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _item.Changed -= Fill;
    }

    private void Fill()
    {
        _month.IsVisible = _item.HasMonth;
        _month.Margin = new Thickness(8, _item.IsFirst ? 2 : 10, 0, 4);
        _month.Text = $"{_item.Day.Year}年{_item.Day.Month}月";
        _month.Foreground = Palette.Secondary;
        _day.Text = $"{_item.Day.Day}日";
        _week.Text = Weekday(_item.Day);
        _count.Text = _item.Count == 0 ? "−" : $"{_item.Count:#,0}件";
        _day.Foreground = _week.Foreground = _item.IsShown ? Palette.Get("ChosenTextBrush") : _item.Count == 0 ? Palette.Secondary : Palette.Text;
        _back.CornerRadius = new CornerRadius(App.IsContrast ? 4 : 8);
        _count.Foreground = _item.IsShown ? Palette.Get("ChosenTextBrush") : Palette.Secondary;
        _bar.Set(_item.Share, _item.IsShown && App.IsContrast);
        Paint();
    }

    private void Paint() => _back.Background = _item.IsShown ? MainWindow.AccentTintBrush() : _back.IsPointerOver ? Palette.Get("HoverBrush") : Brushes.Transparent;

    private sealed class ShareBar : Control
    {
        private readonly Motion _share;
        public ShareBar() => _share = new Motion(this, 0, _ => InvalidateVisual());

        private bool _dark;

        /// <summary>dark は、水色の面に乗るので黒くする時</summary>
        public void Set(double share, bool dark)
        {
            _dark = dark;
            _share.To(share, Spring.Standard);
            InvalidateVisual();
        }

        public override void Render(DrawingContext context)
        {
            context.DrawRectangle(Palette.Get("LineBrush"), null, new RoundedRect(new Rect(Bounds.Size), 2));
            var width = Bounds.Width * Math.Clamp(_share.Value, 0, 1);
            if (width > 0) context.DrawRectangle(_dark ? Brushes.Black : MainWindow.AccentBrush(), null, new RoundedRect(new Rect(0, 0, Math.Max(3, width), Bounds.Height), 2));
        }
    }
}

// ---------- 棒 ----------

/// <summary>10分ごとの棒。棒は右端にそろえて、件数の分だけ左へ伸ばす。</summary>
internal sealed class SlotGraph : Control
{
    private readonly Motion _grow, _fade, _swell;
    private double[] _from = Array.Empty<double>(), _to = Array.Empty<double>();
    private int? _hover, _pinned;
    private int? _lit;
    /// <summary>なぞっている高さ</summary>
    private double _center;

    public SlotGraph()
    {
        Focusable = true;
        _grow = new Motion(this, 1, _ => InvalidateVisual());
        _fade = new Motion(this, 0, _ => InvalidateVisual());
        _swell = new Motion(this, 0, _ => InvalidateVisual());
        FocusAdorner = null;
        AutomationProperties.SetName(this, "時刻ごとの記録");
    }

    protected override Avalonia.Automation.Peers.AutomationPeer OnCreateAutomationPeer() => new Avalonia.Automation.Peers.ControlAutomationPeer(this);

    public event Action? HoverChanged;
    public event Action<int?>? Pressed;
    public DateTime? Day { get; private set; }
    public IReadOnlyList<TimeSlot> Slots { get; private set; } = Array.Empty<TimeSlot>();
    /// <summary>一番長い棒の長さ</summary>
    public double Reach => Bounds.Width * 0.58;
    public double RowHeight => Slots.Count == 0 ? 1 : Math.Min(26, Bounds.Height / Slots.Count);

    public int? PinnedIndex
    {
        set
        {
            _pinned = value;
            Light();
        }
    }

    /// <summary>詳細を出す棒。固定している間は、なぞっても変えない</summary>
    public int? ShownIndex => _pinned ?? (_hover is { } i && i < Slots.Count && Slots[i].Count > 0 ? i : null);

    public void Show(IReadOnlyList<TimeSlot> slots, DateTime day)
    {
        var most = Math.Max(1, slots.Count == 0 ? 0 : slots.Max(s => s.Count));
        var next = slots.Select(s => (double)s.Count / most).ToArray();
        var now = Enumerable.Range(0, _to.Length).Select(Length).ToArray();
        var same = Slots.Count == slots.Count;
        if (Day != day)
        {
            _hover = null;
            _swell.To(0, new Spring(0.2, 0));
        }
        (Slots, Day) = (slots, day);
        var changed = !next.SequenceEqual(_to);
        (_from, _to) = (same ? now : new double[next.Length], next);
        if (changed)
        {
            _grow.Jump(0);
            _grow.To(1, Spring.Standard);
        }
        Light();
        InvalidateVisual();
    }

    private double Length(int i) => Math.Max(0, _from[i] + (_to[i] - _from[i]) * _grow.Value);

    private void Light()
    {
        if (ShownIndex is { } i) _lit = i;
        _fade.To(ShownIndex == null ? 0 : 1, new Spring(0.2, 0));
        InvalidateVisual();
    }

    /// <summary>なぞった所の棒を、波のように少し伸ばして太くする</summary>
    private double Swell(int i)
    {
        // 固定した棒は、なぞっていなくても伸びたまま
        if (i == _pinned && i != _hover) return 1;
        return _swell.Value * Timeline.Swell((i + 0.5) * RowHeight - _center, RowHeight);
    }

    private void Hover(int? index, double y = 0)
    {
        if (index is < 0 || index >= Slots.Count) index = null;
        if (index != null)
        {
            _center = y;
            InvalidateVisual();
        }
        _swell.To(index == null ? 0 : 1, new Spring(0.2, 0));
        if (index == _hover) return;
        _hover = index;
        Light();
        AutomationProperties.SetName(this, ShownIndex is { } i ? $"時刻ごとの記録 {Slots[i].Label}、{Slots[i].Count}件" : "時刻ごとの記録");
        HoverChanged?.Invoke();
    }

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        var y = e.GetPosition(this).Y;
        Hover((int)Math.Floor(y / RowHeight), y);
    }

    protected override void OnPointerExited(PointerEventArgs e) => Hover(null);

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        Focus();
        var i = (int)Math.Floor(e.GetPosition(this).Y / RowHeight);
        Pressed?.Invoke(i >= 0 && i < Slots.Count ? i : null);
        e.Handled = true;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Key == Key.Enter && _hover is { } at) Pressed?.Invoke(at);
        else if (e.Key is Key.Up or Key.Down)
        {
            // 記録のある棒だけを順に選ぶ
            var by = e.Key == Key.Down ? 1 : -1;
            var i = (_hover ?? (by > 0 ? -1 : Slots.Count)) + by;
            while (i >= 0 && i < Slots.Count && Slots[i].Count == 0) i += by;
            if (i >= 0 && i < Slots.Count) Hover(i, (i + 0.5) * RowHeight);
        }
        else return;
        e.Handled = true;
    }

    public override void Render(DrawingContext context)
    {
        // 何もない所でも、なぞったことが分かるようにする
        context.FillRectangle(Brushes.Transparent, new Rect(Bounds.Size));
        double width = Bounds.Width, row = RowHeight, hour = row * Timeline.SlotsPerHour;
        // 1時間分が狭くて文字が入らない時は、時刻を飛ばし飛ばしに出す
        var every = Math.Max(1, (int)Math.Ceiling(18 / hour));
        for (var i = 0; i < Slots.Count; i += Timeline.SlotsPerHour)
        {
            var name = Slots[i].Start / 60;
            if (name % every != 0) continue;
            var y = i * row;
            context.FillRectangle(Palette.Get("LineBrush"), new Rect(0, Math.Round(y), width, 1));
            var title = Text(every == 1 ? $"{name}時台" : $"{name}時", FontWeight.SemiBold, Palette.Text);
            var top = y + (every == 1 && hour > 21 ? 2 : 0);
            context.DrawText(title, new Point(0, top));
            if (every > 1) continue;
            var count = 0;
            for (var k = i; k < Math.Min(i + Timeline.SlotsPerHour, Slots.Count); k++) count += Slots[k].Count;
            context.DrawText(Text(count == 0 ? "−" : $"{count}件", FontWeight.Normal, Palette.Secondary), new Point(title.Width + 7, top));
        }
        for (var i = 0; i < Slots.Count; i++)
        {
            var slot = Slots[i];
            var big = i == _hover || i == ShownIndex;
            var swell = Swell(i);
            var length = (slot.Count == 0 ? 5 : Math.Max(6, Length(i) * Reach)) + swell * (slot.Count == 0 ? 4 : 10);
            var height = Math.Max(1.5, Math.Min(row - 1.5, slot.Count == 0 ? 2.5 : 5)) + swell * 2;
            var bar = new Rect(width - length, (i + 0.5) * row - height / 2, length, height);
            using var _ = context.PushOpacity(big || i == _lit && ShownIndex != null ? 1 : 1 - 0.55 * _fade.Value);
            if (slot.Count == 0)
            {
                context.DrawRectangle(Palette.Get("GuideBrush"), null, new RoundedRect(bar, 1.2));
                continue;
            }
            using var __ = context.PushClip(new RoundedRect(bar, Math.Min(2, height / 2)));
            var x = bar.X;
            foreach (var (kind, count) in slot.Kinds)
            {
                var part = length * count / slot.Count;
                context.FillRectangle(KindLook.Brush(kind), new Rect(x, bar.Y, part + 0.5, height));
                x += part;
            }
        }
        if (IsKeyboardFocusWithin && _hover == null && _pinned == null)
            context.DrawRectangle(null, new Pen(Palette.Get("LineBrush"), 1), new RoundedRect(new Rect(Bounds.Size).Inflate(3), 6));
    }

    private static FormattedText Text(string text, FontWeight weight, IBrush brush) =>
        new(text, CultureInfo.CurrentCulture, FlowDirection.LeftToRight, new Typeface(FontFamily.Default, FontStyle.Normal, weight), 13, brush);
}

// ---------- 詳細 ----------

/// <summary>詳細の札を置く所。棒の高さに合わせて置き、上下にはみ出さないように寄せる。</summary>
internal sealed class CardLayer : Panel
{
    private Rect _area;
    private double _right, _width, _target;

    public void Set(Control? card)
    {
        Children.Clear();
        if (card != null) Children.AddRange(new[] { new Tip(), card });
    }

    public void Place(Rect area, double right, double width, double target)
    {
        if ((area, right, width, target) == (_area, _right, _width, _target)) return;
        (_area, _right, _width, _target) = (area, right, width, target);
        InvalidateMeasure();
        InvalidateArrange();
    }

    protected override Size MeasureOverride(Size available)
    {
        foreach (var child in Children) child.Measure(new Size(Math.Max(0, _width), _area.Height));
        return default;
    }

    protected override Size ArrangeOverride(Size size)
    {
        if (Children.Count < 2) return size;
        var height = Math.Min(Children[1].DesiredSize.Height, _area.Height);
        var top = Math.Clamp(_target - height / 2, _area.Top, Math.Max(_area.Top, _area.Bottom - height));
        Children[1].Arrange(new Rect(_right - _width, top, Math.Max(0, _width), height));
        var edge = Math.Min(18, height / 2);
        Children[0].Arrange(new Rect(_right - 2, Math.Clamp(_target, top + edge, top + height - edge) - 8, 9, 16));
        return size;
    }

    /// <summary>棒を指す三角</summary>
    private sealed class Tip : Control
    {
        public Tip() => IsHitTestVisible = false;

        public override void Render(DrawingContext context)
        {
            var shape = new StreamGeometry();
            using (var g = shape.Open())
            {
                g.BeginFigure(default, true);
                g.LineTo(new Point(9, 8));
                g.LineTo(new Point(0, 16));
                g.EndFigure(true);
            }
            context.DrawGeometry(Palette.Get("PanelBrush"), new Pen(Palette.Get("PanelEdgeBrush"), 1), shape);
        }
    }
}

/// <summary>10分間の中身。なぞっている間は見える分だけ、クリックで固定すると全部を見られる。</summary>
internal sealed class SlotCard : Decorator
{
    private sealed record Line(string App, int Count, HistoryEvent? Event);

    public SlotCard(TimeSlot slot, bool pinned, double room, Action close, Action tree)
    {
        var limit = Peek(slot, room);
        var body = new DockPanel();
        void Top(Control control)
        {
            DockPanel.SetDock(control, Dock.Top);
            body.Children.Add(control);
        }

        var head = new DockPanel();
        if (pinned)
        {
            var x = new Button { Content = new TextBlock { Text = "\uE711", FontSize = 12, Classes = { "icon" } }, Margin = new Thickness(4, -5, -7, -5), Classes = { "plain" } };
            AutomationProperties.SetName(x, "閉じる");
            x.Click += (_, _) => close();
            DockPanel.SetDock(x, Dock.Right);
            head.Children.Add(x);
        }
        var count = new TextBlock { Text = $"{slot.Count}件", FontWeight = FontWeight.SemiBold };
        DockPanel.SetDock(count, Dock.Right);
        head.Children.Add(count);
        head.Children.Add(new TextBlock { Text = slot.Label, FontWeight = FontWeight.SemiBold });
        Top(head);

        var kinds = new WrapPanel { Margin = new Thickness(0, 7, 0, 7) };
        foreach (var (kind, n) in slot.Kinds)
            kinds.Children.Add(new StackPanel
            {
                Orientation = Orientation.Horizontal, Spacing = 5, Margin = new Thickness(0, 0, 12, 0),
                Children = { KindLook.Icon(kind), new TextBlock { Text = $"{n}", FontSize = 13, Foreground = KindLook.Brush(kind), VerticalAlignment = VerticalAlignment.Center } }
            });
        Top(kinds);
        Top(new Border { Height = 1, Background = Palette.Get("LineBrush"), Margin = new Thickness(0, 0, 0, 3) });

        Control foot;
        if (pinned)
        {
            var button = new Button
            {
                Content = "ツリーで表示", HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center,
                CornerRadius = new CornerRadius(6), Margin = new Thickness(0, 9, 0, 0), Classes = { "accent" }
            };
            button.Click += (_, _) => tree();
            foot = button;
        }
        else foot = new TextBlock
        {
            Text = slot.Count > limit ? $"ほか{slot.Count - limit}件　クリックですべて表示" : "クリックで固定",
            FontSize = 11, Foreground = Palette.Secondary, Margin = new Thickness(0, 7, 0, 0)
        };
        DockPanel.SetDock(foot, Dock.Bottom);
        body.Children.Add(foot);

        var lines = new List<Line>();
        var left = pinned ? int.MaxValue : limit;
        foreach (var (name, events) in slot.Apps)
        {
            if (left <= 0) break;
            lines.Add(new Line(name, events.Count, null));
            lines.AddRange(events.Take(left).Select(e => new Line(name, 0, e)));
            left -= events.Count;
        }
        if (pinned)
            // 件数が多い時も重くならないよう、見えている行だけ部品を作る
            body.Children.Add(new ScrollViewer
            {
                MaxHeight = Math.Max(80, Math.Min(320, room - 160)),
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = new ItemsControl
                {
                    ItemsSource = lines, Margin = new Thickness(0, 0, 10, 0),
                    ItemsPanel = new FuncTemplate<Panel?>(() => new VirtualizingStackPanel()),
                    ItemTemplate = new FuncDataTemplate<Line>((line, _) => line == null ? null : Row(line))
                }
            });
        else
        {
            var stack = new StackPanel();
            stack.Children.AddRange(lines.Select(Row));
            body.Children.Add(stack);
        }

        Child = new Border
        {
            Child = body, Padding = new Thickness(13, 11), CornerRadius = new CornerRadius(App.IsContrast ? 4 : 12), Background = Palette.Get("PanelBrush"),
            BorderBrush = Palette.Get("PanelEdgeBrush"), BorderThickness = new Thickness(1), BoxShadow = BoxShadows.Parse("0 4 18 0 #48000000")
        };
    }

    /// <summary>なぞっている間に並べる件数。アプリの見出しも場所を取るので、行と一緒に数える。</summary>
    private static int Peek(TimeSlot slot, double room)
    {
        var left = Math.Max(110, room - 170);
        var count = 0;
        foreach (var (_, events) in slot.Apps)
        {
            left -= 30;
            for (var i = 0; i < events.Count; i++)
            {
                left -= 25;
                if (left < 0 || count == 14) return Math.Max(1, count);
                count++;
            }
        }
        return count;
    }

    private static Control Row(Line line)
    {
        if (line.Event is not { } ev)
            return new TextBlock
            {
                Margin = new Thickness(0, 5, 0, 1), TextTrimming = TextTrimming.CharacterEllipsis,
                Inlines = new() { new Avalonia.Controls.Documents.Run(line.App) { FontWeight = FontWeight.SemiBold }, new Avalonia.Controls.Documents.Run($"  {line.Count}件") { Foreground = Palette.Secondary, FontSize = 12 } }
            };
        var text = ev.Kind == EventKind.AppSwitch ? ev.WindowTitle : EventText.Listed(ev, EventText.Content(ev)).Title;
        var row = new DockPanel { Height = 24 };
        void Left(Control control, double gap)
        {
            control.Margin = new Thickness(0, 0, gap, 0);
            DockPanel.SetDock(control, Dock.Left);
            row.Children.Add(control);
        }
        Left(new TextBlock { Text = $"{ev.Time:HH:mm}", FontSize = 13, Foreground = Palette.Secondary, VerticalAlignment = VerticalAlignment.Center }, 7);
        Left(KindLook.Icon(ev.Kind), 5);
        if (EventText.Route(ev) is { } route)
        {
            // 行を増やさずに「どこから → どこへ」を添える。場所を空けるため、操作の名前は絵だけにする
            var way = new TextBlock
            {
                Text = route, FontSize = 12, MaxWidth = 150, Margin = new Thickness(8, 0, 0, 0), Foreground = Palette.Secondary,
                TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center
            };
            DockPanel.SetDock(way, Dock.Right);
            row.Children.Add(way);
            ToolTip.SetTip(row, $"{text}\n{EventText.Listed(ev, EventText.Content(ev)).Note}");
        }
        else Left(new TextBlock { Text = KindLook.Label(ev.Kind), FontSize = 13, Foreground = KindLook.Brush(ev.Kind), VerticalAlignment = VerticalAlignment.Center }, 7);
        row.Children.Add(new TextBlock
        {
            Text = text.Trim().Replace("\r\n", "\n").Split('\n')[0], FontSize = 13, TextTrimming = TextTrimming.CharacterEllipsis,
            VerticalAlignment = VerticalAlignment.Center
        });
        return row;
    }
}
