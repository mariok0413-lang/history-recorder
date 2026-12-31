using Avalonia;
using Avalonia.Animation;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>上のタブで日付を選び、その日の操作をカードで見る画面（Mac版の HistoryCardsView と同じ仕様）。</summary>
public sealed class CardsView : UserControl
{
    /// <summary>一度に作る枚数。下まで送ったら、続きを足す</summary>
    private const int Batch = 12;

    private readonly DayPicker _days = new(Orientation.Horizontal, item => new DayTab(item)) { Padding = new Thickness(12, 7) };
    private readonly CardGrid _grid = new() { Margin = new Thickness(12, 12, 12, 12) };
    private readonly ScrollViewer _scroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
    private readonly TextBlock _empty = new() { FontSize = 15, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly HashSet<string> _zoomed = new(), _whole = new();
    private readonly HashSet<int> _opened = new();
    private Dictionary<int, CardView> _views = new();
    private List<HistoryCard> _cards = new();
    private int _shown = Batch;
    private DateTime? _day;
    private readonly DaySwipe _swipe = new();
    private readonly TranslateTransform _shift = new();
    private readonly Motion _slide;
    private int _side = 1;

    public CardsView()
    {
        ScrollViewer.SetHorizontalScrollBarVisibility(_days, ScrollBarVisibility.Hidden);
        ScrollViewer.SetVerticalScrollBarVisibility(_days, ScrollBarVisibility.Disabled);
        _days.Chosen += day => DayChosen?.Invoke(day);
        // 普通のマウスのホイール（縦だけ）でも、横に並んだタブを送れるようにする
        _days.AddHandler(PointerWheelChangedEvent, (_, e) =>
        {
            if (_days.Scroll is not { } scroll) return;
            var by = e.Delta.X != 0 ? e.Delta.X : e.Delta.Y;
            var most = Math.Max(0, scroll.Extent.Width - scroll.Viewport.Width);
            scroll.Offset = new Vector(Math.Clamp(scroll.Offset.X - by * 80, 0, most), 0);
            e.Handled = true;
        }, RoutingStrategies.Tunnel);

        var line = new Border { Height = 1 };
        line.Bind(Border.BackgroundProperty, this.GetResourceObservable("LineBrush"));
        _empty.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable("SecondaryBrush"));
        _scroll.Content = _grid;
        _scroll.ScrollChanged += (_, _) =>
        {
            if (_shown >= _cards.Count || _scroll.Offset.Y + _scroll.Viewport.Height * 2 < _scroll.Extent.Height) return;
            _shown += Batch;
            Fill();
        };
        // 日付を変えた時は、選んだタブのある側から入ってくる（新しい日付は左、前の日付は右）
        var cards = new Panel { Background = Brushes.Transparent, ClipToBounds = true, Children = { _scroll, _empty } };
        _scroll.RenderTransform = _shift;
        _slide = new Motion(this, 1, at =>
        {
            _shift.X = 60 * _side * (1 - at);
            _scroll.Opacity = Math.Clamp(at, 0, 1);
        });
        // 2本指の左右スワイプでも、日付を切り替える。縦に送る動きには触らない
        cards.AddHandler(PointerWheelChangedEvent, (_, e) =>
        {
            var step = _swipe.Move(e.Delta.X, e.Delta.Y, Environment.TickCount64);
            if (step != 0 && _days.Beside(step) is { } day) DayChosen?.Invoke(day);
            if (_swipe.IsSideways == true) e.Handled = true;
        }, RoutingStrategies.Tunnel);
        var body = new DockPanel();
        DockPanel.SetDock(_days, Dock.Top);
        DockPanel.SetDock(line, Dock.Top);
        body.Children.AddRange(new Control[] { _days, line, cards });
        Content = body;
        ActualThemeVariantChanged += (_, _) =>
        {
            _views.Clear();
            Fill();
        };
    }

    public event Action<DateTime>? DayChosen;

    internal void Show(IReadOnlyList<DayCount> days, List<HistoryCard> cards, DateTime day, string empty)
    {
        _days.Show(days, day);
        var before = _day;
        if (_day != day.Date)
        {
            _day = day.Date;
            _shown = Batch;
            _views.Clear();
            foreach (var set in new[] { _zoomed, _whole }) set.Clear();
            _opened.Clear();
            _scroll.Offset = default; // 日付を変えたら、一番上から見せる
        }
        _cards = cards;
        _empty.Text = empty;
        _empty.IsVisible = cards.Count == 0;
        Fill();
        if (before is not { } old || old == day.Date) return;
        _side = day.Date > old ? -1 : 1;
        _slide.Jump(0);
        _slide.To(1, Spring.Standard);
    }

    /// <summary>変わっていないカードは、作り直さずにそのまま使う。</summary>
    private void Fill()
    {
        var next = new Dictionary<int, CardView>();
        foreach (var card in _cards.Take(_shown))
            next[card.Id] = _views.TryGetValue(card.Id, out var old) && old.Count == card.Events.Count
                ? old : new CardView(card, _opened, _zoomed, _whole);
        _views = next;
        var wanted = next.Values.ToList();
        if (_grid.Children.SequenceEqual(wanted)) return;
        // 続きを足すだけの時は、今ある物を外さない
        if (_grid.Children.Count < wanted.Count && _grid.Children.SequenceEqual(wanted.Take(_grid.Children.Count)))
        {
            _grid.Children.AddRange(wanted.Skip(_grid.Children.Count));
            return;
        }
        _grid.Children.Clear();
        _grid.Children.AddRange(wanted);
    }
}

/// <summary>日付のタブ1つ</summary>
internal sealed class DayTab : Decorator
{
    private readonly DayItem _item;
    private readonly TextBlock _day = new() { FontWeight = FontWeight.SemiBold }, _week = new() { FontSize = 12, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(3, 0, 0, 1) };
    private readonly TextBlock _count = new() { FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly Border _back = new() { CornerRadius = new CornerRadius(10), Padding = new Thickness(9, 4, 9, 5), MinWidth = 62, Margin = new Thickness(0, 0, 4, 0) };

    public DayTab(DayItem item)
    {
        _item = item;
        _back.Transitions = new Transitions { new BrushTransition { Property = Border.BackgroundProperty, Duration = TimeSpan.FromMilliseconds(140) } };
        _back.Child = new StackPanel
        {
            Children = { new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Children = { _day, _week } }, _count }
        };
        _back.PointerEntered += (_, _) => Paint();
        _back.PointerExited += (_, _) => Paint();
        Child = _back;
        Fill();
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _item.Changed += Fill;
        Fill();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _item.Changed -= Fill;
    }

    private void Fill()
    {
        _day.Text = $"{_item.Day.Month}/{_item.Day.Day}";
        _week.Text = DayRow.Weekday(_item.Day);
        _count.Text = _item.Count == 0 ? "−" : $"{_item.Count:#,0}件";
        _day.Foreground = _week.Foreground = _item.IsShown ? Palette.Get("ChosenTextBrush") : Palette.Text;
        _back.CornerRadius = new CornerRadius(App.IsContrast ? 4 : 10);
        _count.Foreground = _item.IsShown ? Palette.Get("ChosenTextBrush") : Palette.Secondary;
        for (Visual? v = this; v != null; v = Avalonia.VisualTree.VisualExtensions.GetVisualParent(v))
            if (v is ListBoxItem box) { AutomationProperties.SetName(box, _item.ToString()); break; }
        Paint();
    }

    private void Paint() => _back.Background = _item.IsShown ? MainWindow.AccentTintBrush() : _back.IsPointerOver ? Palette.Get("HoverBrush") : Brushes.Transparent;
}

/// <summary>広さに合わせて列を増やし、同じ段のカードは上をそろえて並べる。</summary>
internal sealed class CardGrid : Panel
{
    private const double Least = 400, Gap = 9;

    private static (int Columns, double Width) Split(double width)
    {
        var columns = Math.Max(1, (int)((width + Gap) / (Least + Gap)));
        return (columns, Math.Max(0, (width - Gap * (columns - 1)) / columns));
    }

    protected override Size MeasureOverride(Size available)
    {
        var width = double.IsFinite(available.Width) ? available.Width : Least;
        var (columns, each) = Split(width);
        double height = 0, line = 0;
        for (var i = 0; i < Children.Count; i++)
        {
            Children[i].Measure(new Size(each, double.PositiveInfinity));
            line = Math.Max(line, Children[i].DesiredSize.Height);
            if (i % columns != columns - 1 && i != Children.Count - 1) continue;
            height += line + (i == Children.Count - 1 ? 0 : Gap);
            line = 0;
        }
        return new Size(width, height);
    }

    protected override Size ArrangeOverride(Size size)
    {
        var (columns, each) = Split(size.Width);
        double top = 0, line = 0;
        for (var i = 0; i < Children.Count; i++)
        {
            var height = Children[i].DesiredSize.Height;
            Children[i].Arrange(new Rect(i % columns * (each + Gap), top, each, height));
            line = Math.Max(line, height);
            if (i % columns != columns - 1) continue;
            top += line + Gap;
            line = 0;
        }
        return size;
    }
}

/// <summary>カード1枚。押すと、1件ずつの時刻や場所が下に出る。</summary>
internal sealed class CardView : Border
{
    public int Count { get; }

    public CardView(HistoryCard card, HashSet<int> opened, HashSet<string> zoomed, HashSet<string> whole)
    {
        Count = card.Events.Count;
        CornerRadius = new CornerRadius(App.IsContrast ? 4 : 14);
        Background = Palette.Get("RecordCardBrush");
        (BorderBrush, BorderThickness) = (Palette.Get("RecordCardEdgeBrush"), new Thickness(1));
        ClipToBounds = true;
        var body = new StackPanel();
        Child = body;
        // いつも見えている所。どこを押しても開閉する。
        // 開いた後の詳細は、画像を拡大したりするので、押しても閉じない
        var front = new StackPanel { Spacing = 7, Margin = new Thickness(12, 9, 12, 11) };

        var expands = card.Kind != EventKind.AppSwitch;
        var brush = KindLook.Brush(card.Kind);
        var chevron = new Chevron { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center, IsOpen = opened.Contains(card.Id) };
        var round = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(11), Background = Palette.Get("HoverBrush"), Margin = new Thickness(7, 0, 0, 0), IsVisible = expands, Child = chevron };
        var head = new DockPanel { Background = Brushes.Transparent, MinHeight = 22 };
        void Add(Control control, Dock dock)
        {
            DockPanel.SetDock(control, dock);
            head.Children.Add(control);
        }
        TextBlock Words(string text, IBrush color, FontWeight weight = FontWeight.Normal) =>
            new() { Text = text, Foreground = color, FontWeight = weight, VerticalAlignment = VerticalAlignment.Center };
        Add(round, Dock.Right);
        Add(Words(card.Time, Palette.Secondary), Dock.Right);
        var icon = KindLook.Icon(card.Kind);
        icon.Margin = new Thickness(0, 0, 6, 0);
        Add(icon, Dock.Left);
        Add(Words(card.Label, brush, FontWeight.SemiBold), Dock.Left);
        if (!card.IsCarried && Count > 1)
        {
            var many = Words($"{Count}件", Palette.Secondary);
            many.Margin = new Thickness(7, 0, 0, 0);
            Add(many, Dock.Left);
        }
        head.Children.Add(new Panel()); // 残りの空き

        var details = new Fold();
        var way = Way(card, brush, opened.Contains(card.Id));
        var place = new Decorator { Child = way };
        if (expands)
        {
            var button = new Button { Content = front, Classes = { "card" } };
            void Name()
            {
                ToolTip.SetTip(button, details.IsOpen ? "詳細を閉じる" : "詳細を表示");
                AutomationProperties.SetName(button, $"{card.Label} {card.Time}、{(details.IsOpen ? "開いています" : "閉じています")}");
            }
            void Open(bool open)
            {
                if (open && details.Child == null) details.Child = Details(card, zoomed, whole); // 開くまでは作らない
                details.IsOpen = chevron.IsOpen = open;
                Name();
            }
            button.Click += (_, _) =>
            {
                if (!opened.Remove(card.Id)) opened.Add(card.Id);
                Open(opened.Contains(card.Id));
                if (card.To.Count > 4) place.Child = Way(card, brush, opened.Contains(card.Id));
            };
            Open(opened.Contains(card.Id));
            body.Children.Add(button);
        }
        else body.Children.Add(front);
        front.Children.Add(head);

        if (card.Text.Length > 0)
        {
            var text = new TextBlock
            {
                Text = card.Text.Length > 600 ? card.Text[..600] : card.Text, FontSize = 15, FontWeight = FontWeight.SemiBold, Foreground = Palette.Text,
                TextWrapping = TextWrapping.Wrap, MaxLines = 3, TextTrimming = TextTrimming.CharacterEllipsis
            };
            front.Children.Add(text);
        }
        front.Children.Add(place);
        body.Children.Add(details);
    }

    private static Control Details(HistoryCard card, HashSet<string> zoomed, HashSet<string> whole)
    {
        var list = new StackPanel { Spacing = 9, Margin = new Thickness(12, 0, 12, 11) };
        list.Children.Add(new Border { Height = 1, Background = Palette.Get("LineBrush") });
        for (var i = 0; i < card.Events.Count; i++)
            list.Children.Add(new MemberView(new MemberNode { Event = card.Events[i], ShowsKind = true, WindowText = card.Events[i].WindowTitle }, $"{card.Id}/{i}", zoomed, whole));
        return list;
    }

    /// <summary>元のアプリ → 先のアプリ。先が多い時は、開くまで3つだけ出す。</summary>
    private static Control Way(HistoryCard card, IBrush brush, bool all)
    {
        var to = card.To;
        var from = Spot(card.From);
        if (to.Count == 0) return from;
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,30,*") };
        from.VerticalAlignment = VerticalAlignment.Center;
        var arrow = new Arrow(brush) { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(arrow, "から");
        var shown = to.Count > 4 && !all ? 3 : to.Count;
        var places = new StackPanel { Spacing = 5 };
        places.Children.AddRange(to.Take(shown).Select(Spot));
        if (shown < to.Count) places.Children.Add(new TextBlock { Text = $"ほか{to.Count - shown}か所", FontSize = 13, Foreground = Palette.Secondary, Margin = new Thickness(9, 0, 0, 0) });
        Grid.SetColumn(arrow, 1);
        Grid.SetColumn(places, 2);
        grid.Children.AddRange(new Control[] { from, arrow, places });
        return grid;
    }

    private static readonly Color[] Tints =
        { Color.Parse("#1E7BE0"), Color.Parse("#E07A10"), Color.Parse("#0C9AA6"), Color.Parse("#6155F5"), Color.Parse("#E0325A"), Color.Parse("#2C9E4B") };

    private static Border Spot(HistoryCard.Spot spot)
    {
        var tint = Tints[Cards.Tint(spot.App)];
        var letter = new Border
        {
            Width = 30, Height = 30, CornerRadius = new CornerRadius(8), Margin = new Thickness(0, 0, 9, 0), VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(tint, 0.18),
            Child = new TextBlock
            {
                Text = spot.App.Length == 0 ? "" : System.Globalization.StringInfo.GetNextTextElement(spot.App).ToUpperInvariant(), FontSize = 15, FontWeight = FontWeight.Bold, Foreground = new SolidColorBrush(tint),
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
            }
        };
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(new TextBlock { Text = spot.App, FontWeight = FontWeight.SemiBold, Foreground = Palette.Text, TextTrimming = TextTrimming.CharacterEllipsis });
        if (spot.Detail.Length > 0)
            words.Children.Add(new TextBlock { Text = spot.Detail.Length > 300 ? spot.Detail[..300] : spot.Detail, FontSize = 12, Foreground = Palette.Secondary, TextTrimming = TextTrimming.CharacterEllipsis });
        DockPanel.SetDock(letter, Dock.Left);
        var box = new Border
        {
            CornerRadius = new CornerRadius(App.IsContrast ? 4 : 10), Padding = new Thickness(8, 6), BorderThickness = new Thickness(1), BorderBrush = Palette.Get("SpotEdgeBrush"), Background = Palette.Get("PanelBrush"), MinHeight = 46,
            Child = new DockPanel { Children = { letter, words } }
        };
        ToolTip.SetTip(box, spot.Detail.Length == 0 ? spot.App : $"{spot.App}　{spot.Detail}");
        return box;
    }

    private sealed class Arrow : Control
    {
        private readonly IBrush _brush;
        public Arrow(IBrush brush) => (_brush, Width, Height) = (brush, 18, 14);

        public override void Render(DrawingContext context)
        {
            var pen = new Pen(_brush, 2, lineCap: PenLineCap.Round);
            context.DrawLine(pen, new Point(1, 7), new Point(16, 7));
            context.DrawLine(pen, new Point(10.5, 1.5), new Point(16.5, 7));
            context.DrawLine(pen, new Point(10.5, 12.5), new Point(16.5, 7));
        }
    }
}
