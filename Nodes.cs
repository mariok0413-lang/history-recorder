using System.Globalization;
using Avalonia;
using Avalonia.Media;
using Avalonia.Media.Imaging;

namespace HistoryRecorder;

/// <summary>ツリー表示用のノード。時刻 → アプリ → 操作 → 詳細の4段。</summary>
public abstract class TreeNode
{
    public virtual IReadOnlyList<TreeNode> Children => Array.Empty<TreeNode>();
    public virtual string Title => "";
    /// <summary>枝の開閉状態を覚えるための印（分・アプリ・操作を順に繋いだ文字列）。</summary>
    public string Key { get; set; } = "";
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
    /// <summary>アプリ名（プロセス名）。絞り込みの判定に使う。</summary>
    public required string AppName { get; init; }
    /// <summary>画面に出す名前。ウィンドウの題名が長い時は、題名の部分だけ
    /// 幅320までに「…」で省く（記録には全部残っている）。</summary>
    public required string DisplayLabel { get; init; }
    public required List<TreeNode> Items { get; init; }
    public override IReadOnlyList<TreeNode> Children => Items;
    public override string Title => Label;

    /// <summary>アプリ名の部分（太字で出す）。</summary>
    public string NamePart => AppName;
    /// <summary>窓の題名の部分（普通の太さ・薄い色で出す）。幅に合わせて省いた物。</summary>
    public string TitlePart { get; init; } = "";
    /// <summary>中身のある枝かどうか。切り替わっただけの枝は、
    /// 矢印なし・普通の太さ・薄い色にする（Mac版と共通）。</summary>
    public bool HasChildren => Items.Count > 0;
    public FontWeight LabelWeight => HasChildren ? FontWeight.SemiBold : FontWeight.Normal;
    public double LabelOpacity => HasChildren ? 1.0 : 0.55;
}

/// <summary>文字の幅を測って、長い題名を「…」で省くための道具。</summary>
public static class TextMeasure
{
    /// <summary>題名の部分の幅の上限（Mac版と共通の決め）。</summary>
    public const double TitleMaxWidth = 320;

    public static double Width(string text, double size, FontWeight weight)
    {
        if (string.IsNullOrEmpty(text)) return 0;
        var ft = new FormattedText(text, CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
            new Typeface(Typeface.Default.FontFamily, FontStyle.Normal, weight), size, Brushes.Black);
        return ft.Width;
    }

    /// <summary>測った幅が maxWidth を超えたら、収まる所で切って「…」を付ける。</summary>
    public static string TruncateToWidth(string text, double maxWidth, double size, FontWeight weight)
    {
        if (Width(text, size, weight) <= maxWidth) return text;
        var lo = 0;
        var hi = text.Length;
        while (lo < hi)
        {
            var mid = (lo + hi + 1) / 2;
            if (Width(text[..mid] + "…", size, weight) <= maxWidth) lo = mid;
            else hi = mid - 1;
        }
        return text[..lo] + "…";
    }
}

public sealed class EventNode : TreeNode
{
    public required HistoryEvent Event { get; init; }
    public override string Title => Event.DisplayLine;

    // 操作の行は「時刻（薄い色）・絵・操作の名前（色つき）・内容」に
    // 分けて出す（Mac版と共通。色は Mac版が実際に使っている物）
    public string TimeText => Event.Time.ToString("HH:mm:ss");
    public string OpName => Event.KindLabel;
    public string ContentText => Event.Summary ?? "";
    public string OpIcon => Event.Kind switch
    {
        EventKind.Click => "\uE962",   // マウス
        EventKind.Copy => "\uE8C8",    // 重なった紙
        EventKind.Cut => "\uE8C6",     // はさみ
        EventKind.Paste => "\uE77F",   // クリップボード
        EventKind.DragDrop => "\uE929", // 手
        _ => ""
    };
    public IBrush OpBrush
    {
        get
        {
            var dark = Avalonia.Application.Current?.ActualThemeVariant
                == Avalonia.Styling.ThemeVariant.Dark;
            var hex = Event.Kind switch
            {
                EventKind.Click => dark ? "#FF9230" : "#FF8D28",
                EventKind.Copy => dark ? "#0091FF" : "#0088FF",
                EventKind.Cut => dark ? "#FF375F" : "#FF2D55",
                EventKind.Paste => dark ? "#00D2E0" : "#00C3D0",
                EventKind.DragDrop => dark ? "#DB34F2" : "#CB30E0",
                _ => "#888888"
            };
            return new SolidColorBrush(Color.Parse(hex));
        }
    }

    public override IReadOnlyList<TreeNode> Children
    {
        get
        {
            // ドラッグ&ドロップは「ドラッグ」「ドロップ」の枝に分けて出す
            if (Event.Kind == EventKind.DragDrop && DragPartNode.TryParse(Event, out var parts))
                return parts;
            return EventDetailNode.HasDetail(Event)
                ? new TreeNode[] { new EventDetailNode(Event) }
                : Array.Empty<TreeNode>();
        }
    }
}

/// <summary>ドラッグ&ドロップの内訳の行（ドラッグ／ドロップ）。
/// 保存の形式は変えず、詳細の「どこから：」「どこへ：」の行から組み立てる。
/// その行が無い古い記録は、今まで通り詳細をそのまま出す。</summary>
public sealed class DragPartNode : TreeNode
{
    public override string Title => $"{Head} {Item} {Place}";
    public required string Head { get; init; }
    public required string Item { get; init; }
    public required string Place { get; init; }

    public static bool TryParse(HistoryEvent ev, out List<TreeNode> parts)
    {
        parts = new List<TreeNode>();
        if (string.IsNullOrWhiteSpace(ev.Detail)) return false;
        var lines = ev.Detail.Replace("\r\n", "\n").Split('\n');
        var item = lines[0].Trim();
        string? from = null, to = null;
        foreach (var line in lines)
        {
            if (line.StartsWith("どこから：")) from = line["どこから：".Length..].Trim();
            if (line.StartsWith("どこへ：")) to = line["どこへ：".Length..].Trim();
        }
        if (item.Length == 0 || from == null || to == null) return false;
        parts.Add(new DragPartNode { Head = "ドラッグ", Item = item, Place = from });
        parts.Add(new DragPartNode { Head = "ドロップ", Item = item, Place = to });
        return true;
    }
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
                roots.Add(new MinuteNode { Label = minute, Items = curApps, Key = minute });
                curApp = null;
            }
            var appLabel = string.IsNullOrWhiteSpace(ev.WindowTitle)
                ? ev.AppName
                : $"{ev.AppName}　{ev.WindowTitle}";
            if (appLabel != curApp)
            {
                curApp = appLabel;
                curEvents = new List<TreeNode>();
                var displayLabel = string.IsNullOrWhiteSpace(ev.WindowTitle)
                    ? ev.AppName
                    : $"{ev.AppName}　{TextMeasure.TruncateToWidth(ev.WindowTitle, TextMeasure.TitleMaxWidth, 14, FontWeight.SemiBold)}";
                curApps!.Add(new AppNode
                {
                    Label = appLabel,
                    AppName = ev.AppName,
                    DisplayLabel = displayLabel,
                    TitlePart = string.IsNullOrWhiteSpace(ev.WindowTitle)
                        ? ""
                        : TextMeasure.TruncateToWidth(ev.WindowTitle, TextMeasure.TitleMaxWidth, 14, FontWeight.Normal),
                    Items = curEvents,
                    Key = curMinute + "\n" + appLabel
                });
            }
            // アプリ切替は、枝ができること自体が記録になるので、
            // 枝の中に同じ内容の行は出さない（名前が重なって見えるため）
            if (ev.Kind == EventKind.AppSwitch) continue;
            curEvents!.Add(new EventNode
            {
                Event = ev,
                Key = curMinute + "\n" + curApp + "\n" + ev.Time.Ticks + "\n" + ev.Kind
            });
        }
        return roots;
    }
}
