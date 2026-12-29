using Avalonia.Media.Imaging;

namespace HistoryRecorder;

/// <summary>ツリー表示用のノード。時刻 → アプリ → 操作 → 詳細の4段。</summary>
public abstract class TreeNode
{
    public virtual IReadOnlyList<TreeNode> Children => Array.Empty<TreeNode>();
    public virtual string Title => "";
}

public sealed class MinuteNode : TreeNode
{
    public required string Label { get; init; }
    public required List<TreeNode> Items { get; init; }
    public override IReadOnlyList<TreeNode> Children => Items;
    public override string Title => Label;
}

public sealed class AppNode : TreeNode
{
    public required string Label { get; init; }
    public required List<TreeNode> Items { get; init; }
    public override IReadOnlyList<TreeNode> Children => Items;
    public override string Title => Label;
}

public sealed class EventNode : TreeNode
{
    public required HistoryEvent Event { get; init; }
    public override string Title => Event.DisplayLine;
    public override IReadOnlyList<TreeNode> Children =>
        EventDetailNode.HasDetail(Event) ? new TreeNode[] { new EventDetailNode(Event) } : Array.Empty<TreeNode>();
}

public sealed class EventDetailNode : TreeNode
{
    private readonly HistoryEvent _ev;
    private Bitmap? _bitmap;
    private bool _bitmapTried;

    public EventDetailNode(HistoryEvent ev) => _ev = ev;

    public static bool HasDetail(HistoryEvent ev) =>
        !string.IsNullOrWhiteSpace(ev.Detail) || ev.ImageFile != null;

    public string DetailText => _ev.Detail ?? "";

    public Bitmap? Image
    {
        get
        {
            if (_bitmapTried) return _bitmap;
            _bitmapTried = true;
            try
            {
                if (_ev.ImageFile != null)
                {
                    var path = Path.Combine(Store.ImgDir, _ev.ImageFile);
                    if (File.Exists(path)) _bitmap = new Bitmap(path);
                }
            }
            catch { _bitmap = null; }
            return _bitmap;
        }
    }

    public bool HasImage => Image != null;
}

public static class TreeBuilder
{
    /// <summary>イベントの並びを「分 → アプリ → 操作」のツリーに組み立てる（新しい順）。</summary>
    public static List<TreeNode> Build(IEnumerable<HistoryEvent> events)
    {
        var roots = new List<TreeNode>();
        var sorted = events.OrderByDescending(e => e.Time).ToList();
        string? curMinute = null;
        List<TreeNode>? curApps = null;
        string? curApp = null;
        List<TreeNode>? curEvents = null;

        foreach (var ev in sorted)
        {
            var minute = $"{ev.Time:yyyy/MM/dd HH:mm}";
            if (minute != curMinute)
            {
                curMinute = minute;
                curApps = new List<TreeNode>();
                roots.Add(new MinuteNode { Label = minute, Items = curApps });
                curApp = null;
            }
            var appLabel = string.IsNullOrWhiteSpace(ev.WindowTitle)
                ? ev.AppName
                : $"{ev.AppName}　{ev.WindowTitle}";
            if (appLabel != curApp)
            {
                curApp = appLabel;
                curEvents = new List<TreeNode>();
                curApps!.Add(new AppNode { Label = appLabel, Items = curEvents });
            }
            // アプリ切替は、枝ができること自体が記録になるので、
            // 枝の中に同じ内容の行は出さない（名前が重なって見えるため）
            if (ev.Kind == EventKind.AppSwitch) continue;
            curEvents!.Add(new EventNode { Event = ev });
        }
        return roots;
    }
}
