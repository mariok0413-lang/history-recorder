namespace HistoryRecorder;

/// <summary>カード1枚。続きの操作（コピーと貼り付け、同じ所での続けたクリック）を1枚にまとめる。</summary>
public sealed class HistoryCard
{
    public required int Id { get; init; }
    /// <summary>古い順</summary>
    public List<HistoryEvent> Events { get; } = new();

    public HistoryEvent First => Events[0];
    public HistoryEvent Last => Events[^1];
    public EventKind Kind => First.Kind;
    public bool IsCarried => Kind is EventKind.Copy or EventKind.Cut && Events.Count > 1;

    /// <summary>見出し。「コピー → 貼り付け」のように、流れが分かる名前</summary>
    public string Label
    {
        get
        {
            var name = Kind == EventKind.AppSwitch ? "アクティブ" : First.KindLabel;
            return IsCarried ? $"{name} → 貼り付け" : name;
        }
    }

    public string Time
    {
        get
        {
            var (from, to) = ($"{First.Time:HH:mm}", $"{Last.Time:HH:mm}");
            return from == to ? from : $"{from}〜{to}";
        }
    }

    public string Text => Kind switch
    {
        EventKind.AppSwitch => "",
        EventKind.Click => string.Join("、", Events.Select(e => Title(e).Split('\n')[0])),
        _ => Title(First).Trim()
    };

    public readonly record struct Spot(string App, string Detail)
    {
        /// <summary>「explorer「書類」」の形の文から</summary>
        public static Spot Parse(string place)
        {
            var at = place.IndexOf('「');
            return at < 0 ? new Spot(place.Trim(), "") : new Spot(place[..at].Trim(), place[(at + 1)..].TrimEnd('」', ' '));
        }
    }

    public Spot From => EventText.Ends(First) is { } ends ? Spot.Parse(ends.From) : new Spot(First.AppName, First.WindowTitle);

    /// <summary>行き先。同じ所へ何度も貼り付けた時は1つにする。</summary>
    public List<Spot> To => EventText.Ends(First) is { } ends ? new List<Spot> { Spot.Parse(ends.To) }
        : !IsCarried ? new List<Spot>()
        : Events.Skip(1).Select(e => new Spot(e.AppName, e.WindowTitle)).Distinct().ToList();

    private static string Title(HistoryEvent ev) => EventText.Listed(ev, EventText.Content(ev)).Title.Replace("\r\n", "\n");
}

/// <summary>カードの組み立て（Mac版の Core/Cards.swift と同じ決まり）。</summary>
public static class Cards
{
    /// <summary>新しい順のカード。条件に合う記録が1つでもあれば、流れが分かるよう全部入れたまま出す。</summary>
    public static List<HistoryCard> Build(IReadOnlyList<HistoryEvent> events, TreeBuildOptions filter)
    {
        var cards = new List<HistoryCard>();
        var copied = new Dictionary<string, HistoryCard>();
        HistoryCard? previous = null;
        foreach (var (ev, id) in events.Select((e, i) => (e, i)).Where(x => !TreeBuilder.IsBackgroundSwitch(x.e.AppName, x.e.Kind)).OrderBy(x => x.e.Time))
        {
            HistoryCard? card = null;
            if (ev.Kind == EventKind.Paste) copied.TryGetValue(Key(ev), out card);
            else if (ev.Kind is EventKind.Click or EventKind.AppSwitch && previous is { } p && p.Kind == ev.Kind
                     && p.Last.AppName == ev.AppName && p.Last.WindowTitle == ev.WindowTitle) card = p;
            if (card == null) cards.Add(card = new HistoryCard { Id = id });
            card.Events.Add(ev);
            if (ev.Kind is EventKind.Copy or EventKind.Cut) copied[Key(ev)] = card;
            previous = card;
        }
        cards.Reverse(); // 同じ時刻なら、後の操作を先に出す
        return cards.Where(c => c.Events.Any(filter.Accepts)).OrderByDescending(c => c.Last.Time).ToList();
    }

    /// <summary>同じ物かどうかを比べる文。ファイルは、貼り付けると場所が変わるので名前で比べる。</summary>
    private static string Key(HistoryEvent ev)
    {
        var text = (ev.Detail ?? "").Trim().Replace("\r\n", "\n");
        if (!ev.IsFilePathDetail) return text.Length == 0 ? EventText.Content(ev) : text;
        return "/" + string.Join("/", text.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.TrimEnd('\\').Split('\\')[^1].Trim()));
    }

    /// <summary>アプリの印の色の番号。同じ名前はいつも同じ色で、Mac版とも揃う。</summary>
    public static int Tint(string app) => app.EnumerateRunes().Aggregate(0, (sum, rune) => (sum * 31 + rune.Value) % 9973) % 6;
}
