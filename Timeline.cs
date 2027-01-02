namespace HistoryRecorder;

/// <summary>記録の一覧の見せ方。並び順は、上の切り替えの順番と同じ</summary>
public enum HistoryLook { Tree, Timeline, Cards, Calendar }

/// <summary>タイムラインの棒1本分（10分間）の記録。新しい順に並ぶ。</summary>
public sealed class TimeSlot
{
    /// <summary>0時からの分</summary>
    public required int Start { get; init; }
    public List<HistoryEvent> Events { get; } = new();
    public int Count => Events.Count;
    public string Label => $"{Clock(Start)}〜{Clock(Start + Timeline.Step - 1)}";

    /// <summary>棒の中の色分けと凡例の順番。古い種類の記録は最後にまとめる。</summary>
    public List<(EventKind Kind, int Count)> Kinds
    {
        get
        {
            var counts = Events.GroupBy(e => e.Kind).ToDictionary(g => g.Key, g => g.Count());
            return Timeline.Kinds.Concat(counts.Keys.Except(Timeline.Kinds).OrderBy(k => k))
                .Where(counts.ContainsKey).Select(k => (k, counts[k])).ToList();
        }
    }

    /// <summary>アプリごとに分けた記録。最後に使ったアプリが先</summary>
    public List<(string Name, List<HistoryEvent> Events)> Apps =>
        Events.GroupBy(e => e.AppName).Select(g => (g.Key, g.ToList())).ToList();

    private static string Clock(int minutes) => $"{minutes / 60:00}:{minutes % 60:00}";
}

/// <summary>日付の一覧の1行</summary>
public readonly record struct DayCount(DateTime Day, int Count);

/// <summary>時刻順の棒の組み立て（Mac版の Core/Timeline.swift と同じ決まり）。</summary>
public static class Timeline
{
    public const int Step = 10;
    public const int SlotsPerHour = 60 / Step;
    public static readonly EventKind[] Kinds =
        { EventKind.Copy, EventKind.Paste, EventKind.Cut, EventKind.Click, EventKind.DragDrop, EventKind.AppSwitch };

    /// <summary>なぞった所からの距離に応じた、棒の伸び具合（0〜1）</summary>
    public static double Swell(double distance, double row)
    {
        var x = distance / Math.Max(14, row * 0.9);
        return Math.Exp(-x * x);
    }

    /// <summary>新しい時刻から順に、記録のない時間も含めて並べる。時間の範囲はどの日も同じにして、
    /// 日付を変えても同じ時刻が同じ高さに出るようにする。</summary>
    public static List<TimeSlot> Slots(IEnumerable<HistoryEvent> events, TreeBuildOptions filter, (int First, int Last) hours)
    {
        var slots = Enumerable.Range(0, (hours.Last - hours.First + 1) * SlotsPerHour)
            .Select(i => new TimeSlot { Start = hours.First * 60 + i * Step }).ToList();
        foreach (var ev in events.Where(filter.Accepts).OrderByDescending(e => e.Time))
        {
            var i = (ev.Time.Hour * 60 + ev.Time.Minute - hours.First * 60) / Step;
            if (ev.Time.Hour >= hours.First && i < slots.Count) slots[i].Events.Add(ev);
        }
        slots.Reverse();
        return slots;
    }
}

/// <summary>日ごとの件数のための集計。中身は持たず、日時・アプリ・種類だけを覚える。</summary>
public sealed class DayTally
{
    private readonly Dictionary<DateTime, Dictionary<(string App, EventKind Kind, int Minutes), int>> _days = new();

    public void Add(DateTime time, string app, EventKind kind)
    {
        if (TreeBuilder.IsBackgroundSwitch(app, kind)) return;
        if (!_days.TryGetValue(time.Date, out var counts)) _days[time.Date] = counts = new();
        var key = (app, kind, time.Hour * 60 + time.Minute);
        counts[key] = counts.GetValueOrDefault(key) + 1;
    }

    /// <summary>記録のある日を新しい順に並べ、条件に合う件数を付ける。</summary>
    public List<DayCount> Days(TreeBuildOptions filter) => _days
        .Select(d => new DayCount(d.Key, d.Value.Where(c => filter.Accepts(c.Key.App, c.Key.Kind, c.Key.Minutes)).Sum(c => c.Value)))
        .OrderByDescending(d => d.Day).ToList();

    /// <summary>全部の日の記録が入る時間の範囲（何時台から何時台まで）</summary>
    public (int First, int Last)? Hours
    {
        get
        {
            var all = _days.Values.SelectMany(d => d.Keys).Select(k => k.Minutes / 60).ToList();
            return all.Count == 0 ? null : (all.Min(), all.Max());
        }
    }
}
