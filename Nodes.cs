using System.Globalization;
using Avalonia;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>ツリー表示用のノード。時刻 → アプリ → 操作の順で、続けてした同じ操作は1つにまとめる。</summary>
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

/// <summary>1件の操作。全文・場所・小さい画像を、開かなくても見えるように出す。</summary>
public sealed class MemberNode : TreeNode
{
    public required HistoryEvent Event { get; init; }
    /// <summary>1件だけの操作かどうか。まとめた枝の中では、操作の名前は枝の方に出ている。</summary>
    public bool ShowsKind { get; init; }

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

    public override string Title => $"{TimeText} {OpName} {ContentText}";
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
        // ハイコントラストでは、同じ系統のまま明るくする
        var hex = App.IsContrast ? kind switch
        {
            EventKind.Click => "#DCAB76",
            EventKind.Copy => "#86B4E0",
            EventKind.Cut => "#DE93A3",
            EventKind.Paste => "#79C4BA",
            EventKind.DragDrop => "#C79FD6",
            _ => "#A3A9B0"
        } : kind switch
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
    /// <summary>省かずに全部の「アクティブ」を並べる（タイムラインの詳細と中身を揃える時）。</summary>
    public bool EverySwitch;

    public bool Accepts(HistoryEvent ev) => !TreeBuilder.IsBackgroundSwitch(ev.AppName, ev.Kind)
        && Accepts(ev.AppName, ev.Kind, ev.Time.Hour * 60 + ev.Time.Minute);

    /// <summary>条件に合うかどうか。minutes は0時からの分</summary>
    public bool Accepts(string app, EventKind kind, int minutes) =>
        (FilterApps.Count == 0 || FilterApps.Contains(app))
        && (FilterKinds.Count == 0 || FilterKinds.Contains(kind))
        && (FromMinutes is not int f || minutes >= f)
        && (UntilMinutes is not int u || minutes <= u);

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

    public static bool IsBackgroundSwitch(string app, EventKind kind) =>
        kind == EventKind.AppSwitch && BackgroundProcesses.Contains(app);

    /// <summary>イベントの並びを「見出し → アプリ → 操作」のツリーに
    /// 組み立てる（新しい順）。同じアプリの操作が続く所を1つの枝にまとめ、
    /// 切り替えただけのアプリは「アクティブ」の枝にまとめる。
    /// 同じ操作が2回以上続いたら「〇件」の枝にまとめる（Mac版と共通）。</summary>
    public static List<TreeNode> Build(IEnumerable<HistoryEvent> events, TreeBuildOptions opt)
    {
        var sorted = events.Where(opt.Accepts).OrderByDescending(e => e.Time).ToList();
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
            // 使った順のまま、同じアプリの操作が続く所を1つにまとめる。
            // 切り替えただけのアプリは、間に入っても分けない（Mac版と共通）
            var operations = items.Where(e => e.Kind != EventKind.AppSwitch).ToList();
            var operated = operations.Select(e => e.AppName).ToHashSet(StringComparer.Ordinal);
            var children = new List<(DateTime SortKey, TreeNode Node)>();
            foreach (var ops in Runs(operations, e => e.AppName))
                children.Add((ops[0].Time, BuildAppNode(hKey, ops[0].AppName, ops)));

            // 「アクティブ」の枝：切り替えただけのアプリの切り替えを、
            // 同じアプリ・題名が続く所は1件にまとめて並べる
            var switches = items
                .Where(e => e.Kind == EventKind.AppSwitch && (opt.EverySwitch || !operated.Contains(e.AppName)))
                .ToList();
            if (switches.Count > 0)
            {
                var nodes = new List<TreeNode>();
                foreach (var ev in switches)
                {
                    if (!opt.EverySwitch && nodes.Count > 0 && nodes[^1] is SwitchedNode last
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

    /// <summary>同じ物が続く所ごとに分ける。</summary>
    private static List<List<HistoryEvent>> Runs<T>(List<HistoryEvent> items, Func<HistoryEvent, T> by)
    {
        var runs = new List<List<HistoryEvent>>();
        foreach (var ev in items)
        {
            if (runs.Count == 0 || !EqualityComparer<T>.Default.Equals(by(runs[^1][0]), by(ev)))
                runs.Add(new List<HistoryEvent>());
            runs[^1].Add(ev);
        }
        return runs;
    }

    private static AppNode BuildAppNode(string hKey, string app, List<HistoryEvent> ops)
    {
        var titles = ops.Select(e => e.WindowTitle).Distinct().ToList();
        var sharedTitle = titles.Count == 1 ? titles[0] : "";
        var multiTitle = titles.Count > 1;

        // 枝の印は古い側の記録で決める（新しい記録が増えても、開閉の状態が保たれる）
        var key = hKey + "\n" + app + "\n" + ops[^1].Time.Ticks;

        // 同じ操作が2件以上続いた時だけまとめる（Mac版と共通）
        var children = new List<TreeNode>();
        foreach (var run in Runs(ops, e => e.Kind))
        {
            var members = run.Select(ev => (TreeNode)new MemberNode
            {
                Event = ev,
                ShowsKind = run.Count == 1,
                WindowText = multiTitle ? ev.WindowTitle : ""
            }).ToList();
            if (run.Count == 1) children.AddRange(members);
            else children.Add(new RunNode
            {
                Newest = run[0],
                Items = members,
                Key = key + "\n" + run[^1].Time.Ticks + "\n" + run[0].Kind
            });
        }

        var appLabel = string.IsNullOrWhiteSpace(sharedTitle) ? app : $"{app}　{sharedTitle}";
        var displayTitle = string.IsNullOrWhiteSpace(sharedTitle)
            ? ""
            : sharedTitle.Length > 300 ? sharedTitle[..300] : sharedTitle; // 幅に入らない分は、行の方で省く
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
            Key = key
        };
    }

    /// <summary>見出しのキーと表示。10分なら「2026/12/30 02:20 〜 02:29」。</summary>
    internal static (string Key, string Label) Heading(DateTime time, int interval)
    {
        var startMinute = time.Minute / interval * interval;
        var start = new DateTime(time.Year, time.Month, time.Day, time.Hour, startMinute, 0);
        if (interval == 1) return ($"{start:yyyy/MM/dd HH:mm}", $"{start:yyyy/MM/dd HH:mm}");
        var end = start.AddMinutes(interval - 1);
        return ($"{start:yyyy/MM/dd HH:mm}", $"{start:yyyy/MM/dd HH:mm} 〜 {end:HH:mm}");
    }
}
