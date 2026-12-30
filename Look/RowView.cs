using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>一覧の1行の見た目</summary>
internal sealed class RowView : Decorator
{
    private readonly Action<TreeRow> _toggle;
    private readonly HashSet<string> _zoomed, _whole;
    private readonly Chevron _chevron = new() { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
    private TreeRow _row;

    public RowView(TreeRow row, Action<TreeRow> toggle, HashSet<string> zoomed, HashSet<string> whole)
    {
        (_row, _toggle, _zoomed, _whole) = (row, toggle, zoomed, whole);
        _chevron.IsOpen = row.Expanded;
        Child = Build();
    }

    public void Update(TreeRow row)
    {
        var same = row.Look == _row.Look && row.Depth == _row.Depth;
        _row = row;
        _chevron.IsOpen = row.Expanded;
        if (same) return;
        (_chevron.Parent as Panel)?.Children.Remove(_chevron);
        Child = Build();
    }

    private Control Build()
    {
        var left = _row.Depth * RowWidths.Indent;
        switch (_row.Node)
        {
            case MemberNode member:
                return new MemberView(member, _row.Key, _zoomed, _whole)
                {
                    Margin = new Thickness(left + RowWidths.ChevronWidth + 6, 5, 0, 5)
                };
            case EventDetailNode detail:
                return Detail(detail, new Thickness(left + RowWidths.ChevronWidth / 2 + 8, 6, 0, 6));
            case TextNode text:
                return new SelectableTextBlock
                {
                    Text = text.Text, TextWrapping = TextWrapping.Wrap, MaxWidth = 640, HorizontalAlignment = HorizontalAlignment.Left,
                    Foreground = Palette.Secondary, Margin = new Thickness(left + RowWidths.ChevronWidth / 2 + 8, 6, 0, 6)
                };
        }

        var line = new DockPanel { VerticalAlignment = VerticalAlignment.Center };
        var slot = new Panel { Width = RowWidths.ChevronWidth, Margin = new Thickness(0, 0, 6, 0) };
        if (_row.Expandable) slot.Children.Add(_chevron);
        DockPanel.SetDock(slot, Avalonia.Controls.Dock.Left);
        line.Children.Add(slot);
        Fill(line);
        var height = _row.Depth == 0 ? 34 : 28;
        var margin = new Thickness(left, 0, 0, 0);
        if (!_row.Expandable) return new Border { Child = line, Height = height, Margin = margin };
        var button = new Button { Content = line, Height = height, Margin = margin };
        button.Classes.Add("row");
        button.Click += (_, _) => _toggle(_row);
        AutomationProperties.SetName(button, _row.Node.Title);
        return button;
    }

    private void Fill(DockPanel line)
    {
        var text = new TextBlock { TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
        switch (_row.Node)
        {
            case MinuteNode m:
                text.Text = m.Label;
                text.FontSize = 17;
                text.FontWeight = FontWeight.Bold;
                break;
            case AppNode a:
                Add(text, a.NamePart, weight: FontWeight.SemiBold);
                Add(text, a.TitlePart, Palette.Secondary);
                Add(text, a.CountText);
                ToolTip.SetTip(line, a.Label);
                break;
            case ActiveNode:
                line.Children.Add(Dock(new ActiveIcon { Margin = new Thickness(0, 0, 9, 0) }));
                Add(text, "アクティブ", Palette.Get("ActiveBrush"), FontWeight.SemiBold);
                break;
            case SwitchedNode s:
                line.Children.Add(Time(s.TimeText));
                Add(text, s.AppName);
                Add(text, s.WindowTitle, Palette.Secondary);
                if (s.WindowTitle.Length > 0) ToolTip.SetTip(line, s.WindowTitle);
                break;
            case EventNode e:
                line.Children.Add(Time(e.TimeText));
                line.Children.Add(Icon(e.OpIcon, e.OpBrush));
                Add(text, e.OpName, e.OpBrush);
                Add(text, EventText.Content(e.Event));
                Add(text, e.WindowText, Palette.Secondary);
                break;
            case RunNode r:
                line.Children.Add(Time(r.TimeText));
                line.Children.Add(Icon(r.OpIcon, r.OpBrush));
                Add(text, r.OpName, r.OpBrush);
                Add(text, r.CountText);
                break;
            case StepNode s:
                Add(text, s.Head, OpVisuals.Brush(EventKind.DragDrop), FontWeight.SemiBold);
                break;
            case ItemNode i:
                Add(text, i.Name);
                Add(text, i.Place, Palette.Secondary);
                break;
        }
        line.Children.Add(text);
    }

    private static void Add(TextBlock block, string text, IBrush? brush = null, FontWeight? weight = null)
    {
        if (string.IsNullOrEmpty(text)) return;
        var inlines = block.Inlines ??= new InlineCollection();
        if (inlines.Count > 0) inlines.Add(new Run("\u2002")); // 少し広い空白
        var run = new Run(text.Replace('\n', ' ').Replace('\r', ' '));
        if (brush != null) run.Foreground = brush;
        if (weight is { } w) run.FontWeight = w;
        inlines.Add(run);
    }

    private static T Dock<T>(T control) where T : Control
    {
        DockPanel.SetDock(control, Avalonia.Controls.Dock.Left);
        return control;
    }

    internal static TextBlock Time(string text) => Dock(new TextBlock
    {
        Text = text, Foreground = Palette.Secondary, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center
    });

    private static TextBlock Icon(string glyph, IBrush brush)
    {
        var icon = Dock(new TextBlock
        {
            Text = glyph, Foreground = brush, FontSize = 15, Width = 20, Margin = new Thickness(0, 0, 8, 0),
            TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center
        });
        icon.Classes.Add("icon");
        return icon;
    }

    private Control Detail(EventDetailNode detail, Thickness margin)
    {
        var stack = new StackPanel { Spacing = 8, Margin = margin };
        if (_row.Event?.ImageFile is { } file)
            stack.Children.Add(new ClickPicture(file, small: false) { HorizontalAlignment = HorizontalAlignment.Left, MaxWidth = ClickPicture.Large.Width });
        if (detail.HasDetailText)
            stack.Children.Add(new SelectableTextBlock
            {
                Text = detail.DetailText.Trim(), TextWrapping = TextWrapping.Wrap, MaxWidth = 640,
                HorizontalAlignment = HorizontalAlignment.Left, Foreground = Palette.Secondary
            });
        if (detail.HasPlace) stack.Children.Add(MemberView.Labelled(detail.PlaceLabel, detail.PlaceText));
        return stack;
    }
}

/// <summary>「アクティブ」の枝の、小さなウィンドウの絵</summary>
internal sealed class ActiveIcon : Control
{
    public ActiveIcon() => (Width, Height, VerticalAlignment) = (17, 14, VerticalAlignment.Center);

    public override void Render(DrawingContext context)
    {
        var brush = Palette.Get("ActiveBrush");
        var pen = new Pen(brush, 1.4);
        context.DrawRectangle(null, pen, new Rect(0.7, 0.7, Bounds.Width - 1.4, Bounds.Height - 1.4), 3, 3);
        context.DrawLine(pen, new Point(1, 4.6), new Point(Bounds.Width - 1, 4.6));
    }
}

/// <summary>まとめた枝の中の1件。小さな画像と文を最初から並べ、画像は押すと大きくなる。</summary>
internal sealed class MemberView : DockPanel
{
    public MemberView(MemberNode node, string key, HashSet<string> zoomed, HashSet<string> whole)
    {
        var ev = node.Event;
        var (title, note) = EventText.Listed(ev, EventText.Content(ev));
        var time = RowView.Time(node.TimeText);
        time.VerticalAlignment = VerticalAlignment.Top;
        Children.Add(time);

        var words = new StackPanel { Spacing = 3 };
        var main = Body(title, Palette.Text);
        words.Children.Add(main);
        var sub = note.Length > 0 ? Body(note, Palette.Secondary) : null;
        if (sub != null) words.Children.Add(sub);
        var window = EventText.Window(ev, node.WindowText);
        var place = ev.Place is { } p ? Labelled(p.Label, p.Text) : null;
        if (IsLong(title) || IsLong(note) || IsLong(ev.IsFilePathDetail ? ev.Detail : ""))
        {
            var more = new Button();
            more.Classes.Add("link");
            void Apply()
            {
                var all = whole.Contains(key);
                more.Content = all ? "一部を表示" : "すべて表示";
                main.MaxLines = all ? 0 : 8;
                if (sub != null) sub.MaxLines = all ? 0 : 8;
                if (place != null) place.MaxLines = all ? 0 : 8;
            }
            more.Click += (_, _) =>
            {
                if (!whole.Remove(key)) whole.Add(key);
                Apply();
            };
            Apply();
            words.Children.Add(more);
        }
        if (window.Length > 0) words.Children.Add(Labelled("ウィンドウ：", window));
        if (place != null) words.Children.Add(place);

        if (ev.ImageFile is not { } file)
        {
            Children.Add(words);
            return;
        }
        var picture = new ClickPicture(file, small: !zoomed.Contains(key));
        var button = new Button { Content = picture };
        button.Classes.Add("picture");
        var layout = new PicturePanel(button, words, zoomed.Contains(key));
        void Label()
        {
            var text = zoomed.Contains(key) ? "画像を縮小" : "画像を拡大";
            ToolTip.SetTip(button, text);
            AutomationProperties.SetName(button, text);
        }
        Label();
        button.Click += (_, _) =>
        {
            if (!zoomed.Remove(key)) zoomed.Add(key);
            var large = zoomed.Contains(key);
            picture.SetLarge(large);
            layout.Zoom(large);
            Label();
        };
        Children.Add(layout);
    }

    private static bool IsLong(string text) => text.Length > 300 || text.Count(c => c == '\n') >= 8;

    private static SelectableTextBlock Body(string text, IBrush brush) => new()
    {
        Text = text, Foreground = brush, TextWrapping = TextWrapping.Wrap, MaxLines = 8,
        TextTrimming = TextTrimming.CharacterEllipsis
    };

    /// <summary>「場所：C:\…」や「アプリ：メモ帳　題名」の行</summary>
    public static SelectableTextBlock Labelled(string label, string text)
    {
        var block = new SelectableTextBlock { TextWrapping = TextWrapping.Wrap, MaxWidth = 640, HorizontalAlignment = HorizontalAlignment.Left };
        block.Inlines = new InlineCollection { new Run(label) { Foreground = Palette.Secondary }, new Run(text) };
        return block;
    }
}

/// <summary>
/// 小さな画像と文を横に並べ、画像を大きくした時は文を下へ移す。
/// 途中の大きさも毎回ここで決めるので、枠・中の絵・下の行・つなぐ線がずれない。
/// </summary>
internal sealed class PicturePanel : Panel
{
    private static readonly Size Small = new(72, 46);
    private const double Gap = 8;
    private readonly Control _picture, _words;
    private readonly Motion _zoom;
    private Rect _pictureAt, _wordsAt;

    public PicturePanel(Control picture, Control words, bool large)
    {
        (_picture, _words) = (picture, words);
        Children.Add(picture);
        Children.Add(words);
        _zoom = new Motion(this, large ? 1 : 0, _ => InvalidateMeasure());
    }

    public void Zoom(bool large) => _zoom.To(large ? 1 : 0, Spring.Standard);

    protected override Size MeasureOverride(Size available)
    {
        var width = double.IsFinite(available.Width) ? available.Width : ClickPicture.Large.Width;
        var p = Math.Clamp(_zoom.Value, 0, 1);
        var wide = Math.Min(width, ClickPicture.Large.Width);
        var tall = wide * ClickPicture.Large.Height / ClickPicture.Large.Width;
        var picture = new Size(Small.Width + (wide - Small.Width) * p, Small.Height + (tall - Small.Height) * p);
        var side = Math.Max(0, width - Small.Width - Gap);

        // 文は、消えている間に横から下へ移る
        double beside = 0, below = 0;
        if (p < 1) beside = Height(side);
        if (p > 0) below = Height(width);
        if (p is > 0 and < 0.5) beside = Height(side); // 最後に測った幅で並ぶので、出す方を後にする
        _words.Opacity = Math.Clamp(p < 0.5 ? 1 - p / 0.12 : (p - 0.5) / 0.4, 0, 1);
        _pictureAt = new Rect(picture);
        _wordsAt = p < 0.5
            ? new Rect(Small.Width + Gap, 0, side, beside)
            : new Rect(0, picture.Height + Gap, width, below);
        _picture.Measure(picture);

        // 文の分の高さは画像より先に空けて、下の行と重ならないようにする
        var early = 1 - Math.Pow(1 - p, 3);
        var extra = Math.Max(0, beside - Small.Height);
        return new Size(width, picture.Height + extra + (Gap + below - extra) * early);
    }

    private double Height(double width)
    {
        _words.Measure(new Size(width, double.PositiveInfinity));
        return _words.DesiredSize.Height;
    }

    protected override Size ArrangeOverride(Size size)
    {
        _picture.Arrange(_pictureAt);
        _words.Arrange(_wordsAt);
        return size;
    }
}

/// <summary>クリックの画像。読み込む前から場所を取っておき、開く動きの途中で高さが変わらないようにする。</summary>
internal sealed class ClickPicture : Border
{
    public static readonly Size Large = new(560, 360);

    private readonly string _file;
    private readonly Image _image = new() { Stretch = Stretch.Uniform };
    private bool _large, _loadedLarge, _attached;
    private int _turn;
    private Bitmap? _bitmap;

    public ClickPicture(string file, bool small)
    {
        (_file, _large) = (file, !small);
        ClipToBounds = true;
        CornerRadius = new CornerRadius(small ? 6 : 10);
        Background = Palette.Get("ChipBrush");
        RenderOptions.SetBitmapInterpolationMode(_image, BitmapInterpolationMode.HighQuality);
        Child = _image;
    }

    public void SetLarge(bool large)
    {
        _large = large;
        CornerRadius = new CornerRadius(large ? 10 : 6);
        if (large && !_loadedLarge) _ = Load(); // 縮める時は、大きい画像をそのまま使う
    }

    protected override Size MeasureOverride(Size available)
    {
        var width = Math.Min(double.IsFinite(available.Width) ? available.Width : Large.Width, Large.Width);
        var size = new Size(width, width * Large.Height / Large.Width);
        Child?.Measure(size);
        return size;
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _attached = true;
        _ = Load();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _attached = false;
        _turn++;
        Swap(null);
    }

    private async Task Load()
    {
        var turn = ++_turn;
        var large = _large;
        var path = Path.Combine(Store.ImgDir, _file);
        var loaded = await Task.Run(() =>
        {
            try
            {
                using var stream = File.OpenRead(path);
                return large ? new Bitmap(stream) : Bitmap.DecodeToWidth(stream, 200, BitmapInterpolationMode.HighQuality);
            }
            catch { return null; }
        });
        if (turn != _turn || !_attached)
        {
            loaded?.Dispose();
            return;
        }
        _loadedLarge = large && loaded != null;
        if (loaded != null)
        {
            Swap(loaded);
            Child = _image;
            return;
        }
        Child = new TextBlock
        {
            Text = large ? "画像が見つかりません" : "―", Foreground = Palette.Secondary,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
        };
        ToolTip.SetTip(this, "画像が見つかりません");
    }

    private void Swap(Bitmap? next)
    {
        var old = _bitmap;
        _bitmap = next;
        _image.Source = next;
        if (old != null) Dispatcher.UIThread.Post(old.Dispose, DispatcherPriority.Background);
    }
}
