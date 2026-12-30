using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>
/// 記録の一覧。枝を開くと、中身が上から広がり、下の行がその分だけ滑らかに動く。
/// 記録が増えた時は、変わった行だけを直す（全部を作り直さないので、引っかからない）。
/// </summary>
public sealed class HistoryList : UserControl
{
    private readonly ScrollViewer _scroll;
    private readonly RowsPanel _panel;
    private readonly RowWidths _widths = new();
    private readonly HashSet<string> _expanded = new();
    private IReadOnlyList<TreeNode> _roots = Array.Empty<TreeNode>();
    private List<TreeRow> _rows = new();

    public HistoryList()
    {
        _panel = new RowsPanel { Margin = new Thickness(14, 10) };
        _scroll = new ScrollViewer
        {
            Content = _panel,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        _panel.Attach(_scroll, Toggle);
        Content = _scroll;
        ActualThemeVariantChanged += (_, _) => _panel.Redraw();
    }

    /// <summary>開いた・閉じた・増えたなどで、並ぶ行が変わった</summary>
    public event Action? RowsChanged;

    /// <summary>今並んでいる行を、途中で切らずに見せるのに必要な幅</summary>
    public double NeededWidth => _widths.Widest(_rows);

    /// <summary>中身を入れ替える。fresh は、別の日に移った時など、開き方も最初に戻す時。</summary>
    public void Show(IReadOnlyList<TreeNode> roots, bool fresh)
    {
        var previous = _roots.Count > 0 ? _roots[0] : null;
        if (fresh)
        {
            _expanded.Clear();
            _widths.Forget();
        }
        // 一番新しい時刻は開いておく。前の時刻を閉じていた人には、勝手に開いて見せない
        if (roots.Count > 0)
        {
            var newest = roots[0];
            var same = !fresh && previous?.Key == newest.Key;
            var follow = fresh || previous == null || _expanded.Contains(previous.Key);
            if (follow && !same) _expanded.Add(newest.Key);
            if (_expanded.Contains(newest.Key))
            {
                var known = same ? previous!.Children.Select(c => c.Key).ToHashSet() : new HashSet<string>();
                foreach (var child in newest.Children)
                    if (child.Key.Length > 0 && !known.Contains(child.Key)) _expanded.Add(child.Key);
            }
        }
        _roots = roots;
        Lay(animated: !fresh);
        if (fresh) _scroll.Offset = default;
    }

    /// <summary>見出しを開いて、それが一番上に来るように送る。</summary>
    public void Reveal(string key)
    {
        if (_roots.FirstOrDefault(r => r.Key == key) is not { } root) return;
        _expanded.Add(key);
        _expanded.UnionWith(root.Children.Select(c => c.Key));
        Lay(animated: false);
        // 並べ終わって高さが分かってから送る
        Avalonia.Threading.Dispatcher.UIThread.Post(
            () => _scroll.Offset = new Vector(0, _panel.TopOf(key)), Avalonia.Threading.DispatcherPriority.Background);
    }

    /// <summary>全部の枝を開いて見せる。known にある枝は、閉じてあってもそのままにする。</summary>
    public void ShowOpened(IReadOnlyList<TreeNode> roots, bool fresh)
    {
        static IEnumerable<string> Branches(IEnumerable<TreeNode> nodes) =>
            nodes.Where(n => n.Children.Count > 0).SelectMany(n => Branches(n.Children).Prepend(n.Key));
        var known = fresh ? new HashSet<string>() : Branches(_roots).ToHashSet();
        if (fresh)
        {
            _expanded.Clear();
            _widths.Forget();
        }
        _expanded.UnionWith(Branches(roots).Where(k => k.Length > 0 && !known.Contains(k)));
        _roots = roots;
        Lay(animated: !fresh);
        if (fresh) _scroll.Offset = default;
    }

    private void Toggle(TreeRow row)
    {
        if (!row.Expandable) return;
        if (!_expanded.Remove(row.Key)) _expanded.UnionWith(HistoryRows.Opening(row));
        Lay(animated: true);
    }

    private void Lay(bool animated)
    {
        _rows = HistoryRows.Flatten(_roots, _expanded);
        _panel.SetRows(_rows, animated);
        RowsChanged?.Invoke();
    }
}

/// <summary>行を縦に並べる所。見えている行だけ部品を作り、つなぐ線もここで描く。</summary>
internal sealed class RowsPanel : Control
{
    private sealed class Entry
    {
        public required TreeRow Row;
        public RowView? View;
        public double Height;
        public bool Measured;
        /// <summary>行がどれだけ広がっているか（0〜1）。From から To へ動く。</summary>
        public double From = 1, To = 1;
        /// <summary>並びが入れ替わった時に、前の場所から動いて見せるためのずれ</summary>
        public double Shift;
        public double Top;

        public double Reveal(double p) => Math.Clamp(From + (To - From) * p, 0, 1);
    }

    private const double Margins = 500;
    private readonly Motion _motion;
    private readonly Dictionary<string, double> _heights = new();
    private readonly HashSet<string> _zoomed = new(), _whole = new();
    private List<Entry> _entries = new();
    private ScrollViewer? _scroll;
    private Action<TreeRow> _toggle = _ => { };
    private double _progress = 1;

    public RowsPanel()
    {
        VerticalAlignment = VerticalAlignment.Top;
        _motion = new Motion(this, 1, p =>
        {
            _progress = p;
            InvalidateMeasure();
        });
    }

    public void Attach(ScrollViewer scroll, Action<TreeRow> toggle)
    {
        (_scroll, _toggle) = (scroll, toggle);
        scroll.PropertyChanged += (_, e) =>
        {
            if (e.Property == ScrollViewer.OffsetProperty || e.Property == ScrollViewer.ViewportProperty) InvalidateMeasure();
        };
    }

    public double TopOf(string key) => _entries.FirstOrDefault(e => e.Row.Key == key)?.Top ?? 0;

    /// <summary>色が変わった時に、作り直す。</summary>
    public void Redraw()
    {
        foreach (var entry in _entries) Release(entry);
        InvalidateMeasure();
        InvalidateVisual();
    }

    public void SetRows(List<TreeRow> rows, bool animated)
    {
        var p = _progress;
        var old = _entries;
        if (!animated)
        {
            foreach (var entry in old) Release(entry);
            _heights.Clear();
            _zoomed.Clear();
            _whole.Clear();
            _entries = rows.Select(r => new Entry { Row = r, Height = Guess(r) }).ToList();
            _motion.Jump(1);
            return;
        }

        var known = new Dictionary<string, Entry>();
        foreach (var entry in old) known[entry.Row.Key] = entry;
        var staying = rows.Select(r => r.Key).ToHashSet();

        // 消える行は、動きが終わるまで、すぐ上の残る行の下に置いておく
        var leaving = new Dictionary<string, List<Entry>>();
        var anchor = "";
        var changed = false;
        foreach (var entry in old)
        {
            var shown = entry.Reveal(p);
            if (staying.Contains(entry.Row.Key))
            {
                anchor = entry.Row.Key;
                continue;
            }
            if (shown <= 0.001)
            {
                Release(entry);
                continue;
            }
            (entry.From, entry.To) = (shown, 0);
            if (!leaving.TryGetValue(anchor, out var list)) leaving[anchor] = list = new List<Entry>();
            list.Add(entry);
            changed = true;
        }

        var next = new List<Entry>(rows.Count);
        if (leaving.TryGetValue("", out var first)) next.AddRange(first);
        foreach (var row in rows)
        {
            if (known.TryGetValue(row.Key, out var entry))
            {
                entry.From = entry.Reveal(p);
                entry.To = 1;
                if (entry.From < 1) changed = true;
                entry.Row = row;
                entry.View?.Update(row);
                if (!row.IsTall) entry.Height = Guess(row);
            }
            else
            {
                entry = new Entry { Row = row, Height = Guess(row), From = 0, To = 1 };
                changed = true;
            }
            next.Add(entry);
            if (leaving.TryGetValue(row.Key, out var gone)) next.AddRange(gone);
        }

        // 並びが変わった行は、前にいた所から動かす
        var y = 0.0;
        foreach (var entry in next)
        {
            entry.Shift = known.ContainsKey(entry.Row.Key) ? entry.Top - y : 0;
            if (Math.Abs(entry.Shift) < 0.5) entry.Shift = 0;
            else changed = true;
            y += entry.Height * entry.From;
        }
        _entries = next;
        if (!changed)
        {
            InvalidateMeasure();
            InvalidateVisual();
            return;
        }
        _motion.Jump(0);
        _motion.To(1, Spring.Standard, Settle);
    }

    private void Settle()
    {
        foreach (var entry in _entries)
        {
            if (entry.To == 0) Release(entry);
            entry.From = entry.To;
            entry.Shift = 0;
        }
        _entries.RemoveAll(e => e.To == 0);
        InvalidateMeasure();
    }

    private double Guess(TreeRow row) => row.Node switch
    {
        MinuteNode => 34,
        MemberNode when _heights.TryGetValue(row.Key, out var h) => h,
        MemberNode => row.Event?.ImageFile != null ? 56 : 52,
        _ => 28
    };

    protected override Size MeasureOverride(Size available)
    {
        var width = double.IsFinite(available.Width) ? available.Width : 460;
        var top = (_scroll?.Offset.Y ?? 0) - Margins;
        var bottom = top + Margins * 2 + (_scroll is { Viewport.Height: > 0 } s ? s.Viewport.Height : 1000);
        var y = 0.0;
        foreach (var entry in _entries)
        {
            var reveal = entry.Reveal(_progress);
            var at = y + entry.Shift * (1 - Math.Clamp(_progress, 0, 1));
            // 開き始めの行も、最後の高さで見える所にあれば、先に作っておく
            if (at < bottom && at + entry.Height >= top)
            {
                if (entry.View == null)
                {
                    entry.View = new RowView(entry.Row, _toggle, _zoomed, _whole);
                    LogicalChildren.Add(entry.View);
                    VisualChildren.Add(entry.View);
                }
                entry.View.Measure(new Size(width, double.PositiveInfinity));
                entry.Height = entry.View.DesiredSize.Height;
                if (entry.Row.IsTall) _heights[entry.Row.Key] = entry.Height;
            }
            else if (entry.View is { IsKeyboardFocusWithin: false }) Release(entry);
            entry.Top = at;
            y += entry.Height * reveal;
        }
        return new Size(width, y);
    }

    protected override Size ArrangeOverride(Size size)
    {
        foreach (var entry in _entries)
        {
            if (entry.View is not { } view) continue;
            var reveal = entry.Reveal(_progress);
            view.Clip = reveal < 1 ? new RectangleGeometry(new Rect(0, 0, size.Width, entry.Height * reveal)) : null;
            view.Opacity = reveal;
            view.IsHitTestVisible = entry.To > 0;
            view.Arrange(new Rect(0, entry.Top, size.Width, entry.Height));
        }
        InvalidateVisual();
        return size;
    }

    private void Release(Entry entry)
    {
        if (entry.View == null) return;
        VisualChildren.Remove(entry.View);
        LogicalChildren.Remove(entry.View);
        entry.View = null;
    }

    /// <summary>階層をつなぐ線。親の矢印の真下から降りて、角を丸めて子へ曲がる。</summary>
    public override void Render(DrawingContext context)
    {
        var pen = new Pen(Palette.Get("GuideBrush"), 1.2, lineCap: PenLineCap.Round);
        static double X(int depth) => depth * RowWidths.Indent + RowWidths.ChevronWidth / 2;
        var top = (_scroll?.Offset.Y ?? 0) - Margins;
        var bottom = top + Margins * 2 + (_scroll?.Viewport.Height ?? 1000);
        foreach (var entry in _entries)
        {
            var reveal = entry.Reveal(_progress);
            var height = entry.Height * reveal;
            if (height < 0.5 || entry.Top > bottom || entry.Top + height < top) continue;
            var row = entry.Row;
            var middle = row.Node switch
            {
                MemberNode => 15,
                _ => entry.Height / 2
            };
            using var _ = context.PushClip(new Rect(0, entry.Top, Bounds.Width, height));
            using var __ = context.PushTransform(Matrix.CreateTranslation(0, entry.Top));
            using var ___ = context.PushOpacity(reveal);
            for (var i = 0; i < row.Pass.Length; i++)
                if (row.Pass[i]) context.DrawLine(pen, new Point(X(i), 0), new Point(X(i), entry.Height));
            if (row.Depth > 0)
            {
                var x = X(row.Depth - 1);
                const double radius = 7;
                var end = X(row.Depth) - (row.Expandable ? 7 : 2);
                var shape = new StreamGeometry();
                using (var g = shape.Open())
                {
                    g.BeginFigure(new Point(x, 0), false);
                    g.LineTo(new Point(x, middle - radius));
                    g.QuadraticBezierTo(new Point(x, middle), new Point(x + radius, middle));
                    g.LineTo(new Point(end, middle));
                    g.EndFigure(false);
                }
                context.DrawGeometry(null, pen, shape);
                if (!row.IsLast) context.DrawLine(pen, new Point(x, middle - radius), new Point(x, entry.Height));
            }
            if (row.Expanded)
                context.DrawLine(pen, new Point(X(row.Depth), middle + 8), new Point(X(row.Depth), entry.Height));
        }
    }
}
