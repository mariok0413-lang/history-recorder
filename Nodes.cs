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
    /// <summary>枝の開閉状態を覚えるための印（見出し・アプリ・操作を順に繋いだ文字列）。</summary>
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
    /// <summary>窓の題名の部分（普通の太さ・薄い色で出す）。幅に合わせて省いた物。
    /// 違う窓の操作が混ざる枝では空（操作の行ごとに題名を出す）。</summary>
    public string TitlePart { get; init; } = "";
    /// <summary>操作の数が2件以上の時に出す「〇件」。</summary>
    public string CountText { get; init; } = "";
    /// <summary>中身のある枝かどうか。切り替わっただけの枝は、
    /// 矢印なし・普通の太さ・薄い色にする（Mac版と共通）。</summary>
    public bool HasChildren => Items.Count > 0;
    public FontWeight LabelWeight => HasChildren ? FontWeight.SemiBold : FontWeight.Normal;
    public double LabelOpacity => HasChildren ? 1.0 : 0.55;
}

/// <summary>切り替えただけのアプリをまとめる「アクティブ」の枝（Mac版と共通）。</summary>
public sealed class ActiveNode : TreeNode
{
    public required List<TreeNode> Items { get; init; }
    public override IReadOnlyList<TreeNode> Children => Items;
    public override string Title => "アクティブ";
}

/// <summary>「アクティブ」の中の1件。切り替えた時刻とアプリと題名。</summary>
public sealed class SwitchedNode : TreeNode
{
    public required DateTime Time { get; init; }
    public required string AppName { get; init; }
    public required string WindowTitle { get; init; }
    public string TimeText => Time.ToString("HH:mm:ss");
    public override string Title => $"{TimeText} {AppName} {WindowTitle}";
}

/// <summary>同じ操作が2回以上続いた時にまとめる枝。開くと中身を全部並べる。</summary>
public sealed class RunNode : TreeNode
{
    public required HistoryEvent Newest { get; init; }
    public required List<TreeNode> Items { get; init; }
    public override IReadOnlyList<TreeNode> Children => Items;
    public string TimeText => Newest.Time.ToString("HH:mm:ss");
    public string OpName => Newest.KindLabel;
    public string OpIcon => OpVisuals.Icon(Newest.Kind);
    public IBrush OpBrush => OpVisuals.Brush(Newest.Kind);
    public string CountText => $"{Items.Count}件";
    public override string Title => $"{TimeText} {OpName} {CountText}";
}

/// <summary>まとめた枝の中の1件。時刻・操作・全文・小さい画像を最初から出す。</summary>
public sealed class MemberNode : TreeNode
{
    public required HistoryEvent Event { get; init; }
    private Bitmap? _bitmap;
    private bool _bitmapTried;

    public string TimeText => Event.Time.ToString("HH:mm:ss");
    public string OpName => Event.KindLabel;
    public string OpIcon => OpVisuals.Icon(Event.Kind);
    public IBrush OpBrush => OpVisuals.Brush(Event.Kind);
    /// <summary>違う窓の操作が混ざる枝で、この行の窓の題名（薄い色で出す）。</summary>
    public string WindowText { get; init; } = "";
    public bool HasWindow => WindowText.Length > 0;
    public string WindowLine => HasWindow ? $"ウィンドウ：{WindowText}" : "";

    /// <summary>要約から、操作の名前の繰り返しを取り除いた文。</summary>
    public string ContentText
    {
        get
        {
            var s = Event.Summary ?? "";
            var firstLine = s.Replace("\r\n", "\n").Split('\n')[0];
            if (firstLine == Event.KindLabel) return "";
            var prefix = Event.KindLabel + "：";
            return firstLine.StartsWith(prefix) ? firstLine[prefix.Length..] : firstLine;
        }
    }

    /// <summary>全文。ドラッグ&ドロップは「どこから → どこへ」の形にする。</summary>
    public string DetailText
    {
        get
        {
            if (Event.Kind == EventKind.DragDrop && DragPartNode.TryMemberNote(Event, out var note))
                return note;
            var d = (Event.Detail ?? "").Trim();
            return d.Length > 0 && d != (Event.Summary ?? "").Trim() ? d : "";
        }
    }
    public bool HasDetailText => DetailText.Length > 0;

    public Bitmap? Image
    {
        get
        {
            if (_bitmapTried) return _bitmap;
            _bitmapTried = true;
            try
            {
                if (Event.ImageFile != null)
                {
                    var path = Path.Combine(Store.ImgDir, Event.ImageFile);
                    if (File.Exists(path)) _bitmap = new Bitmap(path);
                }
            }
            catch { _bitmap = null; }
            return _bitmap;
        }
    }
    public bool HasImage => Image != null;
    public override string Title => $"{TimeText} {OpName} {ContentText}";
}

/// <summary>ただの文字だけの枝（ドラッグの全文や「移した先」など）。</summary>
public sealed class TextNode : TreeNode
{
    public required string Text { get; init; }
    public override string Title => Text;
}

/// <summary>操作の行の絵と色（Mac版と共通の色）。</summary>
public static class OpVisuals
{
    public static string Icon(EventKind kind) => kind switch
    {
        EventKind.Click => "\uE962",   // マウス
        EventKind.Copy => "\uE8C8",    // 重なった紙
        EventKind.Cut => "\uE8C6",     // はさみ
        EventKind.Paste => "\uE77F",   // クリップボード
        EventKind.DragDrop => "\uE7C9", // 指を伸ばした手（E929 は Windows 11 ではペンの絵になる）
        _ => ""
    };

    public static IBrush Brush(EventKind kind)
    {
        var dark = Avalonia.Application.Current?.ActualThemeVariant
            == Avalonia.Styling.ThemeVariant.Dark;
        var hex = kind switch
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
    public string OpIcon => OpVisuals.Icon(Event.Kind);
    public IBrush OpBrush => OpVisuals.Brush(Event.Kind);
    /// <summary>違う窓の操作が混ざる枝で、この行の窓の題名（薄い色で出す）。</summary>
    public string WindowText { get; init; } = "";
    public bool HasWindow => WindowText.Length > 0;
    public string WindowLine => HasWindow ? $"ウィンドウ：{WindowText}" : "";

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
/// 保存の形式は変えず、詳細の「どこから：」「どこへ：」「移した先：」の
/// 行から組み立てる。その行が無い古い記録は、今まで通り詳細をそのまま出す。</summary>
public sealed class DragPartNode : TreeNode
{
    public override string Title => $"{Head} {Item} {Place}";
    public required string Head { get; init; }
    public required string Item { get; init; }
    public required string Place { get; init; }
    public List<TreeNode> Items { get; init; } = new();
    public override IReadOnlyList<TreeNode> Children => Items;

    public static bool TryParse(HistoryEvent ev, out List<TreeNode> parts)
    {
        parts = new List<TreeNode>();
        if (string.IsNullOrWhiteSpace(ev.Detail)) return false;
        var detail = ev.Detail.Replace("\r\n", "\n");
        var lines = detail.Split('\n');
        var item = lines[0].Trim();
        string? from = null, to = null;
        var arrived = new List<string>();
        foreach (var line in lines)
        {
            if (line.StartsWith("どこから：")) from = line["どこから：".Length..].Trim();
            else if (line.StartsWith("どこへ：")) to = line["どこへ：".Length..].Trim();
            else if (line.StartsWith("移した先：")) arrived.Add(line["移した先：".Length..].Trim());
        }
        if (item.Length == 0 || from == null || to == null) return false;
        // 運んだ物の全文（「どこから：」の前の部分）。項目名と違う時だけ、
        // ドラッグの下に全文の枝を付ける（名前だけでは分からない時のため）
        var payload = detail;
        var sep = detail.IndexOf("\n\nどこから：", StringComparison.Ordinal);
        if (sep >= 0) payload = detail[..sep].Trim();
        var drag = new DragPartNode { Head = "ドラッグ", Item = item, Place = from };
        if (payload.Length > 0 && payload != item)
            drag.Items.Add(new TextNode { Text = payload });
        var drop = new DragPartNode { Head = "ドロップ", Item = item, Place = to };
        // 「ドロップ」の下には、動かした後の場所を出す
        if (arrived.Count > 0)
            drop.Items.Add(new TextNode { Text = "移した先：" + string.Join("\n", arrived) });
        parts.Add(drag);
        parts.Add(drop);
        return true;
    }

    /// <summary>まとめた枝の中の1件に出す注記（「どこから → どこへ」と全文）。</summary>
    public static bool TryMemberNote(HistoryEvent ev, out string note)
    {
        note = "";
        if (string.IsNullOrWhiteSpace(ev.Detail)) return false;
        var detail = ev.Detail.Replace("\r\n", "\n");
        string? from = null, to = null;
        var arrived = new List<string>();
        foreach (var line in detail.Split('\n'))
        {
            if (line.StartsWith("どこから：")) from = line["どこから：".Length..].Trim();
            else if (line.StartsWith("どこへ：")) to = line["どこへ：".Length..].Trim();
            else if (line.StartsWith("移した先：")) arrived.Add(line["移した先：".Length..].Trim());
        }
        if (from == null || to == null) return false;
        var parts = new List<string> { $"{from} → {to}" };
        var payload = detail;
        var sep = detail.IndexOf("\n\nどこから：", StringComparison.Ordinal);
        if (sep >= 0) payload = detail[..sep].Trim();
        var item = detail.Split('\n')[0].Trim();
        if (payload.Length > 0 && payload != item) parts.Add(payload);
        if (arrived.Count > 0) parts.Add("移した先：" + string.Join("\n", arrived));
        note = string.Join("\n", parts);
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
        !string.IsNullOrWhiteSpace(ev.Detail) || ev.ImageFile != null || ev.Place != null;

    /// <summary>詳細の本文。ファイルの場所は「場所：」の行に出すので、
    /// 本文には出さない（二重に出さないため）。</summary>
    public string DetailText =>
        _ev.Place is { Label: "場所：" } ? "" : _ev.Detail ?? "";
    public bool HasDetailText => DetailText.Trim().Length > 0;

    public string PlaceLabel => _ev.Place?.Label ?? "";
    public string PlaceText => _ev.Place?.Text ?? "";
    public bool HasPlace => _ev.Place != null;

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

/// <summary>一覧の組み立ての条件。絞り込みは記録そのものには触らない。</summary>
public sealed class TreeBuildOptions
{
    /// <summary>見出しを何分ごとにまとめるか（1 / 5 / 10 / 30）。</summary>
    public int GroupMinutes = 10;
    /// <summary>アプリの絞り込み。空なら「すべて」。</summary>
    public IReadOnlySet<string> FilterApps = new HashSet<string>();
    /// <summary>操作の絞り込み。空なら「すべて」。AppSwitch は「アクティブ」。</summary>
    public IReadOnlySet<EventKind> FilterKinds = new HashSet<EventKind>();
    /// <summary>日時の絞り込み（その日の中の分。0〜1439）。null は絞らない。</summary>
    public int? FromMinutes;
    public int? UntilMinutes;

    public bool FilterActive => FilterApps.Count > 0 || FilterKinds.Count > 0
        || FromMinutes != null || UntilMinutes != null;
}

public static class TreeBuilder
{
    /// <summary>裏で動く部品（OS の仕組み）。記録には残るが、一覧には出さない。
    /// 普通のアプリは隠さない。迷う物は残す方にする。</summary>
    private static readonly HashSet<string> BackgroundProcesses = new(StringComparer.OrdinalIgnoreCase)
    {
        "consent", "LockApp", "TextInputHost", "ShellExperienceHost", "SearchHost"
    };

    /// <summary>イベントの並びを「見出し → アプリ → 操作」のツリーに
    /// 組み立てる（新しい順）。同じアプリは見出しの中で1つの枝にまとめ、
    /// 切り替えただけのアプリは「アクティブ」の枝にまとめる。
    /// 同じ操作が2回以上続いたら「〇件」の枝にまとめる（Mac版と共通）。</summary>
    public static List<TreeNode> Build(IEnumerable<HistoryEvent> events, TreeBuildOptions opt)
    {
        bool Accepts(HistoryEvent ev)
        {
            if (ev.Kind == EventKind.AppSwitch && BackgroundProcesses.Contains(ev.AppName))
                return false;
            if (opt.FilterApps.Count > 0 && !opt.FilterApps.Contains(ev.AppName)) return false;
            if (opt.FilterKinds.Count > 0 && !opt.FilterKinds.Contains(ev.Kind)) return false;
            var minutes = ev.Time.Hour * 60 + ev.Time.Minute;
            if (opt.FromMinutes is int f && minutes < f) return false;
            if (opt.UntilMinutes is int u && minutes > u) return false;
            return true;
        }

        var sorted = events.Where(Accepts).OrderByDescending(e => e.Time).ToList();
        var roots = new List<TreeNode>();

        // 見出しごとに分ける（並びは新しい順のまま）
        var headings = new List<(string Key, string Label, List<HistoryEvent> Items)>();
        foreach (var ev in sorted)
        {
            var (key, label) = Heading(ev.Time, opt.GroupMinutes);
            if (headings.Count == 0 || headings[^1].Key != key)
                headings.Add((key, label, new List<HistoryEvent>()));
            headings[^1].Items.Add(ev);
        }

        foreach (var (hKey, hLabel, items) in headings)
        {
            // アプリごとに1つに集める。並びは先に出てきた順（＝最後に使った順）
            var appGroups = new List<(string App, List<HistoryEvent> Items)>();
            var appIndex = new Dictionary<string, int>(StringComparer.Ordinal);
            foreach (var ev in items)
            {
                if (!appIndex.TryGetValue(ev.AppName, out var idx))
                {
                    idx = appGroups.Count;
                    appIndex[ev.AppName] = idx;
                    appGroups.Add((ev.AppName, new List<HistoryEvent>()));
                }
                appGroups[idx].Items.Add(ev);
            }

            var children = new List<(DateTime SortKey, TreeNode Node)>();
            var switchedApps = new HashSet<string>(StringComparer.Ordinal);
            foreach (var (app, appItems) in appGroups)
            {
                var ops = appItems.Where(e => e.Kind != EventKind.AppSwitch).ToList();
                if (ops.Count == 0)
                {
                    switchedApps.Add(app);
                    continue;
                }
                children.Add((ops[0].Time, BuildAppNode(hKey, app, ops)));
            }

            // 「アクティブ」の枝：切り替えただけのアプリの切り替えを、
            // 同じアプリ・題名が続く所は1件にまとめて並べる
            var switches = items
                .Where(e => e.Kind == EventKind.AppSwitch && switchedApps.Contains(e.AppName))
                .ToList();
            if (switches.Count > 0)
            {
                var nodes = new List<TreeNode>();
                foreach (var ev in switches)
                {
                    if (nodes.Count > 0 && nodes[^1] is SwitchedNode last
                        && last.AppName == ev.AppName && last.WindowTitle == ev.WindowTitle)
                    {
                        // 続いている所は、古い方の時刻で1件にする（Mac版と同じ）
                        nodes[^1] = new SwitchedNode
                        {
                            Time = ev.Time, AppName = ev.AppName, WindowTitle = ev.WindowTitle
                        };
                        continue;
                    }
                    nodes.Add(new SwitchedNode
                    {
                        Time = ev.Time, AppName = ev.AppName, WindowTitle = ev.WindowTitle
                    });
                }
                children.Add((switches[0].Time, new ActiveNode
                {
                    Items = nodes,
                    Key = hKey + "\n#active"
                }));
            }

            var ordered = children.OrderByDescending(c => c.SortKey).Select(c => c.Node).ToList();
            roots.Add(new MinuteNode { Label = hLabel, Items = ordered, Key = hKey });
        }
        return roots;
    }

    private static AppNode BuildAppNode(string hKey, string app, List<HistoryEvent> ops)
    {
        var titles = ops.Select(e => e.WindowTitle).Distinct().ToList();
        var sharedTitle = titles.Count == 1 ? titles[0] : "";
        var multiTitle = titles.Count > 1;

        // 同じ操作は、枝の中で全部まとめる（Mac版の Tree と同じ組み立て。
        // 枝の並びは、その操作が最初に出てきた順＝一番新しい順）
        var children = new List<TreeNode>();
        var kindGroups = new List<(EventKind Kind, List<HistoryEvent> Items)>();
        var kindIndex = new Dictionary<EventKind, int>();
        foreach (var ev in ops)
        {
            if (!kindIndex.TryGetValue(ev.Kind, out var idx))
            {
                idx = kindGroups.Count;
                kindIndex[ev.Kind] = idx;
                kindGroups.Add((ev.Kind, new List<HistoryEvent>()));
            }
            kindGroups[idx].Items.Add(ev);
        }
        foreach (var (kind, run) in kindGroups)
        {
            if (run.Count >= 2)
            {
                var members = run.Select(ev => new MemberNode
                {
                    Event = ev,
                    WindowText = multiTitle ? ev.WindowTitle : ""
                }).Cast<TreeNode>().ToList();
                children.Add(new RunNode
                {
                    Newest = run[0],
                    Items = members,
                    Key = hKey + "\n" + app + "\n" + run[^1].Time.Ticks + "\n" + kind
                });
            }
            else
            {
                children.Add(new EventNode
                {
                    Event = run[0],
                    WindowText = multiTitle ? run[0].WindowTitle : "",
                    Key = hKey + "\n" + app + "\n" + run[0].Time.Ticks + "\n" + kind
                });
            }
        }

        var appLabel = string.IsNullOrWhiteSpace(sharedTitle) ? app : $"{app}　{sharedTitle}";
        var displayTitle = string.IsNullOrWhiteSpace(sharedTitle)
            ? ""
            : TextMeasure.TruncateToWidth(sharedTitle, TextMeasure.TitleMaxWidth, 14, FontWeight.Normal);
        return new AppNode
        {
            Label = appLabel,
            AppName = app,
            DisplayLabel = string.IsNullOrWhiteSpace(sharedTitle)
                ? app
                : $"{app}　{TextMeasure.TruncateToWidth(sharedTitle, TextMeasure.TitleMaxWidth, 14, FontWeight.SemiBold)}",
            TitlePart = displayTitle,
            CountText = ops.Count >= 2 ? $"{ops.Count}件" : "",
            Items = children,
            Key = hKey + "\n" + app
        };
    }

    /// <summary>見出しのキーと表示。10分なら「2026/12/30 02:20 〜 02:29」。</summary>
    private static (string Key, string Label) Heading(DateTime time, int interval)
    {
        var startMinute = time.Minute / interval * interval;
        var start = new DateTime(time.Year, time.Month, time.Day, time.Hour, startMinute, 0);
        if (interval == 1) return ($"{start:yyyy/MM/dd HH:mm}", $"{start:yyyy/MM/dd HH:mm}");
        var end = start.AddMinutes(interval - 1);
        return ($"{start:yyyy/MM/dd HH:mm}", $"{start:yyyy/MM/dd HH:mm} 〜 {end:HH:mm}");
    }
}
