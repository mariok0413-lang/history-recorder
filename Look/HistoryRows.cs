using System.Globalization;
using Avalonia;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>「ドラッグ」「ドロップ」の見出しの行（Mac版と同じく、物の名前は1段下に出す）</summary>
public sealed class StepNode : TreeNode
{
    public required string Head { get; init; }
    public required ItemNode Item { get; init; }
    public override IReadOnlyList<TreeNode> Children => new TreeNode[] { Item };
    public override string Title => Head;
}

/// <summary>運んだ物の名前と、その場所の行</summary>
public sealed class ItemNode : TreeNode
{
    public required string Name { get; init; }
    public required string Place { get; init; }
    public required IReadOnlyList<TreeNode> Items { get; init; }
    public override IReadOnlyList<TreeNode> Children => Items;
    public override string Title => $"{Name} {Place}";
}

/// <summary>一覧の1行。枝を上から順に並べた物。</summary>
public sealed class TreeRow
{
    public required string Key { get; init; }
    public required TreeNode Node { get; init; }
    public required int Depth { get; init; }
    public required bool Expandable { get; init; }
    public required bool Expanded { get; init; }
    public required bool IsLast { get; init; }
    /// <summary>深さごとに、線をそのまま下へ通すかどうか</summary>
    public required bool[] Pass { get; init; }
    /// <summary>詳細と、まとめた枝の中の1件の、元の記録</summary>
    public HistoryEvent? Event { get; init; }

    public bool IsTall => Node is MemberNode or EventDetailNode or TextNode;

    /// <summary>見た目が変わるかどうかを見分ける印</summary>
    public string Look => Node switch
    {
        AppNode a => $"app/{a.NamePart}/{a.TitlePart}/{a.CountText}",
        RunNode r => $"run/{r.Title}",
        EventNode e => $"event/{e.Title}/{e.WindowText}",
        MemberNode m => $"member/{m.Title}/{m.WindowText}",
        _ => $"{Node.GetType().Name}/{Node.Title}"
    } + (Expandable ? "+" : "");
}

/// <summary>枝の組み立て（TreeBuilder の結果）を、開いている所だけ行に並べる。</summary>
public static class HistoryRows
{
    public static List<TreeRow> Flatten(IReadOnlyList<TreeNode> roots, IReadOnlySet<string> expanded)
    {
        var rows = new List<TreeRow>();
        var used = new HashSet<string>();
        void Visit(IReadOnlyList<TreeNode> nodes, string parent, int depth, bool[] pass, HistoryEvent? ev)
        {
            for (var i = 0; i < nodes.Count; i++)
            {
                var node = nodes[i];
                var key = KeyOf(node, parent, i);
                for (var n = 2; !used.Add(key); n++) key = $"{KeyOf(node, parent, i)}#{n}";
                var isLast = i == nodes.Count - 1;
                var children = ChildrenOf(node);
                var open = children.Count > 0 && expanded.Contains(key);
                var own = node switch { EventNode e => e.Event, MemberNode m => m.Event, _ => ev };
                rows.Add(new TreeRow
                {
                    Key = key, Node = node, Depth = depth, Expandable = children.Count > 0,
                    Expanded = open, IsLast = isLast, Pass = pass, Event = own
                });
                if (open) Visit(children, key, depth + 1, depth == 0 ? Array.Empty<bool>() : pass.Append(!isLast).ToArray(), own);
            }
        }
        Visit(roots, "", 0, Array.Empty<bool>(), null);
        return rows;
    }

    /// <summary>1回押した時に一緒に開く枝。「ドラッグ」「ドロップ」は、すぐ中身まで見えるようにする。</summary>
    public static IEnumerable<string> Opening(TreeRow row)
    {
        yield return row.Key;
        if (row.Node is not EventNode) yield break;
        var children = ChildrenOf(row.Node);
        for (var i = 0; i < children.Count; i++)
        {
            if (children[i] is not StepNode step) continue;
            var key = KeyOf(step, row.Key, i);
            yield return key;
        }
    }

    public static string KeyOf(TreeNode node, string parent, int index) => node switch
    {
        { Key.Length: > 0 } => node.Key,
        MemberNode m => $"{parent}\n{m.Event.Time.Ticks}/m",
        SwitchedNode s => $"{parent}\n{s.Time.Ticks}/{s.AppName}",
        StepNode s => $"{parent}\n{s.Head}",
        _ => $"{parent}\n{node.GetType().Name}{index}"
    };

    public static IReadOnlyList<TreeNode> ChildrenOf(TreeNode node)
    {
        if (node is not EventNode) return node.Children;
        var children = node.Children;
        if (!children.Any(c => c is DragPartNode)) return children;
        return children.Select(c => c is DragPartNode part
            ? new StepNode
            {
                Head = part.Head,
                Item = new ItemNode { Name = part.Item, Place = part.Place, Items = part.Items }
            }
            : c).ToList();
    }
}

/// <summary>1件の記録を、一覧の中に並べる時の文（Mac版の listed と同じ決まり）。</summary>
public static class EventText
{
    public static (string Title, string Note) Listed(HistoryEvent ev, string content)
    {
        var whole = (ev.Detail ?? "").Trim();
        if (ev.Kind == EventKind.DragDrop && DragPartNode.TryParse(ev, out var parts)
            && parts[0] is DragPartNode drag && DragPartNode.TryMemberNote(ev, out var note))
            return (drag.Item, note);
        if (whole.Length == 0) return (content.Length == 0 ? ev.KindLabel : content, "");
        if (ev.IsFilePathDetail) return (content, "");
        if (content.StartsWith("ファイル")) return (content, whole);
        return (whole, "");
    }

    /// <summary>要約の1行目から、操作の名前の繰り返しを取り除いた文</summary>
    public static string Content(HistoryEvent ev)
    {
        var first = (ev.Summary ?? "").Replace("\r\n", "\n").Split('\n')[0];
        if (first == ev.KindLabel) return "";
        var prefix = ev.KindLabel + "：";
        return first.StartsWith(prefix, StringComparison.Ordinal) ? first[prefix.Length..] : first;
    }

    /// <summary>この行に添えるウィンドウの題名。「アプリ：」の行に題名が出る時は、同じ事を2回書かない。</summary>
    public static string Window(HistoryEvent ev, string title) => ev.Place is { Label: "アプリ：" } ? "" : title;
}

/// <summary>行を途中で切らずに見せるのに必要な幅を測る。一度測った行は覚えておく。</summary>
public sealed class RowWidths
{
    public const double Indent = 24, ChevronWidth = 20, TitleMax = 320, DetailMax = 480;
    private readonly Dictionary<string, double> _known = new();

    public void Forget() => _known.Clear();

    public double Widest(IEnumerable<TreeRow> rows)
    {
        var most = 0.0;
        foreach (var row in rows)
        {
            var key = row.Look + "/" + row.Depth + (row.IsTall ? row.Key : "");
            if (!_known.TryGetValue(key, out var width)) _known[key] = width = Measure(row);
            most = Math.Max(most, width);
        }
        return most;
    }

    private static double Measure(TreeRow row)
    {
        // 左右の余白・字下げ・矢印。最後の14は、文字の測り方のわずかな違いと縦のつまみの分
        var x = 28 + row.Depth * Indent + ChevronWidth + 6 + 14;
        switch (row.Node)
        {
            case MinuteNode m: return x + Size(m.Label, 17, FontWeight.Bold);
            case AppNode a:
                return x + Size(a.NamePart, 14, FontWeight.SemiBold) + Gap(a.TitlePart, TitleMax) + Gap(a.CountText);
            case ActiveNode: return x + 26 + Size("アクティブ", 14, FontWeight.SemiBold);
            case SwitchedNode s: return x + Clock + Gap(s.AppName) + Gap(s.WindowTitle, TitleMax);
            case EventNode e:
                return x + Clock + 28 + Size(e.OpName) + Gap(EventText.Content(e.Event)) + Gap(e.WindowText, TitleMax);
            case RunNode r: return x + Clock + 28 + Size(r.OpName) + Gap(r.CountText);
            case StepNode s: return x + Size(s.Head, 14, FontWeight.SemiBold);
            case ItemNode i: return x + Size(i.Name) + Gap(i.Place, TitleMax);
            case MemberNode m:
                var (title, note) = EventText.Listed(m.Event, EventText.Content(m.Event));
                var place = m.Event.Place;
                var window = EventText.Window(m.Event, m.WindowText);
                var widest = Math.Max(Math.Max(Longest(title), Longest(note)),
                    Math.Max(Longest(window.Length > 0 ? "ウィンドウ：" + window : ""), Longest(place?.Label + place?.Text)));
                return x + Clock + (m.Event.ImageFile == null ? 0 : 80) + 8 + Math.Min(widest, TitleMax);
            case TextNode t: return x + Math.Min(Longest(t.Text), DetailMax);
            case EventDetailNode d:
                if (row.Event?.ImageFile != null) return x + DetailMax;
                return x + Math.Min(Math.Max(Longest(d.DetailText), Longest(d.PlaceLabel + d.PlaceText)), DetailMax);
            default: return x;
        }
    }

    private static readonly double Clock = Size("00:00:00");

    private static double Gap(string text, double max = double.PositiveInfinity) =>
        string.IsNullOrEmpty(text) ? 0 : 10 + Math.Min(Size(text), max);

    private static double Longest(string? text) =>
        (text ?? "").Replace("\r\n", "\n").Split('\n').Take(8).Select(line => Size(line)).DefaultIfEmpty(0).Max();

    /// <summary>上限の幅を超える長さは測っても変わらないので、頭の方だけ見る。</summary>
    private static double Size(string text, double size = 14, FontWeight weight = FontWeight.Normal)
    {
        if (string.IsNullOrEmpty(text)) return 0;
        if (text.Length > 300) text = text[..300];
        return new FormattedText(text, CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
            new Typeface(FontFamily.Default, FontStyle.Normal, weight), size, Brushes.Black).WidthIncludingTrailingWhitespace;
    }
}
