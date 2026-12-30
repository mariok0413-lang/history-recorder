using System.Globalization;
using Avalonia;
using Avalonia.Media;

namespace HistoryRecorder;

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
    /// <summary>1件の操作の、元の記録</summary>
    public HistoryEvent? Event => (Node as MemberNode)?.Event;

    public bool IsTall => Node is MemberNode;

    /// <summary>見た目が変わるかどうかを見分ける印</summary>
    public string Look => Node switch
    {
        AppNode a => $"app/{a.NamePart}/{a.TitlePart}/{a.CountText}",
        RunNode r => $"run/{r.Title}",
        MemberNode m => $"member/{m.ShowsKind}/{m.Title}/{m.WindowText}",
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
        void Visit(IReadOnlyList<TreeNode> nodes, string parent, int depth, bool[] pass)
        {
            for (var i = 0; i < nodes.Count; i++)
            {
                var node = nodes[i];
                var key = KeyOf(node, parent, i);
                for (var n = 2; !used.Add(key); n++) key = $"{KeyOf(node, parent, i)}#{n}";
                var isLast = i == nodes.Count - 1;
                var children = node.Children;
                var open = children.Count > 0 && expanded.Contains(key);
                rows.Add(new TreeRow
                {
                    Key = key, Node = node, Depth = depth, Expandable = children.Count > 0,
                    Expanded = open, IsLast = isLast, Pass = pass
                });
                if (open) Visit(children, key, depth + 1, depth == 0 ? Array.Empty<bool>() : pass.Append(!isLast).ToArray());
            }
        }
        Visit(roots, "", 0, Array.Empty<bool>());
        return rows;
    }

    /// <summary>1回押した時に一緒に開く枝。時刻の見出しを開いたら、アプリの中まで見えるようにする。</summary>
    public static IEnumerable<string> Opening(TreeRow row) =>
        (row.Node is MinuteNode ? row.Node.Children.Select(c => c.Key) : Enumerable.Empty<string>()).Prepend(row.Key);

    public static string KeyOf(TreeNode node, string parent, int index) => node switch
    {
        { Key.Length: > 0 } => node.Key,
        MemberNode m => $"{parent}\n{m.Event.Time.Ticks}/m",
        SwitchedNode s => $"{parent}\n{s.Time.Ticks}/{s.AppName}",
        _ => $"{parent}\n{node.GetType().Name}{index}"
    };
}

/// <summary>1件の記録を、一覧の中に並べる時の文（Mac版の listed と同じ決まり）。</summary>
public static class EventText
{
    public static (string Title, string Note) Listed(HistoryEvent ev, string content)
    {
        var whole = (ev.Detail ?? "").Trim();
        if (ev.Kind == EventKind.DragDrop && Dragged(whole) is { } drag) return drag;
        if (whole.Length == 0) return (content.Length == 0 ? ev.KindLabel : content, "");
        if (ev.IsFilePathDetail) return (content, "");
        if (content.StartsWith("ファイル")) return (content, whole);
        return (whole, "");
    }

    /// <summary>狭い所に添える「どこから → どこへ」。同じアプリの中で動かした時は、アプリ名の代わりに場所を出す
    /// （Mac版の route と同じ決まり）。</summary>
    public static string? Route(HistoryEvent ev)
    {
        if (ev.Kind != EventKind.DragDrop || Dragged((ev.Detail ?? "").Trim()) is not { } drag) return null;
        static (string App, string Spot) Parts(string place)
        {
            var at = place.IndexOf('「');
            return at < 0 ? (place.Trim(), "") : (place[..at].Trim(), place[(at + 1)..].TrimEnd('」', ' '));
        }
        var ends = drag.Note.Split('\n')[0].Split(" → ", 2);
        var (from, to) = (Parts(ends[0]), Parts(ends[1]));
        return from.App == to.App && from.Spot.Length > 0 && to.Spot.Length > 0 && from.Spot != to.Spot
            ? $"{from.Spot} → {to.Spot}" : $"{from.App} → {to.App}";
    }

    /// <summary>ドラッグ&ドロップの、元の場所と先の場所。場所を残していない古い記録では null。</summary>
    public static (string From, string To)? Ends(HistoryEvent ev)
    {
        if (ev.Kind != EventKind.DragDrop || Dragged((ev.Detail ?? "").Trim()) is not { } drag) return null;
        var ends = drag.Note.Split('\n')[0].Split(" → ", 2);
        return (ends[0], ends[1]);
    }

    /// <summary>運んだ物の名前と、「どこから → どこへ」や前後のパスの文。場所を残していない古い記録では null。</summary>
    private static (string Title, string Note)? Dragged(string detail)
    {
        var text = detail.Replace("\r\n", "\n");
        var start = text.LastIndexOf("\n\nどこから：", StringComparison.Ordinal);
        if (start < 0) return null;
        string? from = null, to = null;
        var arrived = new List<string>();
        foreach (var line in text[start..].Split('\n'))
        {
            if (line.StartsWith("どこから：", StringComparison.Ordinal)) from = line["どこから：".Length..].Trim();
            else if (line.StartsWith("どこへ：", StringComparison.Ordinal)) to = line["どこへ：".Length..].Trim();
            else if (line.StartsWith("移した先：", StringComparison.Ordinal)) arrived.Add(line["移した先：".Length..].Trim());
        }
        if (from == null || to == null) return null;
        var notes = new List<string> { $"{from} → {to}" };
        if (arrived.Count > 0) notes.Add("ドロップ：" + string.Join("\n", arrived));
        return (text[..start].Trim(), string.Join("\n", notes));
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
    public const double Indent = 24, ChevronWidth = 20, TitleMax = 320;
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
            case RunNode r: return x + Clock + 28 + Size(r.OpName) + Gap(r.CountText);
            case MemberNode m:
                var (title, note) = EventText.Listed(m.Event, EventText.Content(m.Event));
                var place = m.Event.Place;
                var window = EventText.Window(m.Event, m.WindowText);
                var widest = Math.Max(Math.Max(Longest(title), Longest(note)),
                    Math.Max(Longest(window.Length > 0 ? "ウィンドウ：" + window : ""), Longest(place?.Label + place?.Text)));
                return x + Clock + (m.ShowsKind ? 28 + Size(m.OpName) + 8 : 0) + (m.Event.ImageFile == null ? 0 : 80) + 8 + Math.Min(widest, TitleMax);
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
