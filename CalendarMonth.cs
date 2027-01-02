namespace HistoryRecorder;

/// <summary>カレンダーの1日分。Level は色の濃さで、記録なしが0、その月で一番多い日が5</summary>
public readonly record struct CalendarDay(DateTime Day, int Count, int Level, bool CanChoose);

/// <summary>カレンダーに出す1か月（Mac版の Core/CalendarMonth.swift と同じ決まり）。</summary>
public sealed class CalendarMonth
{
    public const double UsualHeight = 290;

    /// <summary>その月の1日</summary>
    public DateTime First { get; }
    /// <summary>1日の前に空けるマスの数（日曜始まり）</summary>
    public int Blanks { get; }
    public IReadOnlyList<CalendarDay> Days { get; }
    public int Total => Days.Sum(d => d.Count);
    /// <summary>週の数。4〜6</summary>
    public int Weeks => (Blanks + Days.Count + 6) / 7;

    public static DateTime Start(DateTime day) => new(day.Year, day.Month, 1);

    /// <summary>移れる月の範囲。一番古い記録の月から今月まで</summary>
    public static (DateTime First, DateTime Last) Range(IReadOnlyList<DayCount> counts, DateTime now)
    {
        var last = Start(now);
        var first = counts.Count == 0 ? last : Start(counts.Min(c => c.Day));
        return (first < last ? first : last, last);
    }

    public CalendarMonth(DateTime month, IReadOnlyList<DayCount> counts, DateTime now)
    {
        First = Start(month);
        Blanks = (int)First.DayOfWeek;
        var known = counts.GroupBy(c => c.Day.Date).ToDictionary(g => g.Key, g => g.Sum(c => c.Count));
        var found = Enumerable.Range(0, DateTime.DaysInMonth(First.Year, First.Month))
            .Select(i => First.AddDays(i)).Select(d => (Day: d, Count: known.GetValueOrDefault(d))).ToList();
        var most = Math.Max(1, found.Max(f => f.Count));
        // 記録のある日と今日だけ選べる
        Days = found.Select(f => new CalendarDay(f.Day, f.Count, f.Count == 0 ? 0 : (int)Math.Min(5, f.Count * 5L / most + 1), f.Count > 0 || f.Day == now.Date)).ToList();
    }

    /// <summary>表示中の日の記録を、新しい順に。番号は、その日の何番目に記録したか</summary>
    public static List<(HistoryEvent Event, int Id)> Records(IReadOnlyList<HistoryEvent> events, TreeBuildOptions filter) =>
        events.Select((e, i) => (Event: e, Id: i)).Where(x => filter.Accepts(x.Event))
            .OrderByDescending(x => x.Event.Time).ThenByDescending(x => x.Id).ToList();

    /// <summary>カレンダーの高さ。0は最初の高さ。日付が読めて、下に記録が並べられる所で止める</summary>
    public static double Height(double chosen, double total) =>
        Math.Min(Math.Max(chosen == 0 ? UsualHeight : chosen, 150), Math.Max(150, total - 130));
}
