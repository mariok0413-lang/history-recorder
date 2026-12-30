using System.Text;
using System.Text.Json;

namespace HistoryRecorder;

/// <summary>
/// 記録の保存先。%AppData%\HistoryRecorder\ の下に、
/// logs\yyyy-MM-dd.jsonl（1行1件のJSON）と img\（クリック画像）を置く。
/// </summary>
public static class Store
{
    public static string RootDir { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "HistoryRecorder");

    public static string LogDir { get; } = Path.Combine(RootDir, "logs");
    public static string ImgDir { get; } = Path.Combine(RootDir, "img");

    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = false };
    private static readonly object Gate = new();

    static Store()
    {
        Directory.CreateDirectory(LogDir);
        Directory.CreateDirectory(ImgDir);
    }

    public static string LogPathFor(DateTime day) =>
        Path.Combine(LogDir, $"{day:yyyy-MM-dd}.jsonl");

    public static void Append(HistoryEvent ev)
    {
        try
        {
            var line = JsonSerializer.Serialize(ev, JsonOpts);
            lock (Gate)
            {
                var path = LogPathFor(ev.Time);
                // 電源が落ちるなどで最後の行が書きかけの時は、行を分けて、
                // 今回の記録まで読めなくならないようにする（Mac版と共通）
                var prefix = "";
                if (File.Exists(path))
                {
                    using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                    if (fs.Length > 0)
                    {
                        fs.Seek(-1, SeekOrigin.End);
                        if (fs.ReadByte() != '\n') prefix = "\n";
                    }
                }
                File.AppendAllText(path, prefix + line + "\n", Encoding.UTF8);
            }
        }
        catch
        {
            // 記録の書き込み失敗で本体を落とさない
        }
    }

    /// <summary>
    /// 指定した日数より前の記録を消す。消すのは logs の日付ファイルと、
    /// その中に名前が書いてある画像だけ。他のファイルには触らない。
    /// </summary>
    public static void CleanupOldRecords(int days)
    {
        if (days <= 0) return;
        try
        {
            var cutoff = DateTime.Today.AddDays(-days);
            foreach (var file in Directory.GetFiles(LogDir, "*.jsonl"))
            {
                var name = Path.GetFileNameWithoutExtension(file);
                if (!DateTime.TryParseExact(name, "yyyy-MM-dd",
                        System.Globalization.CultureInfo.InvariantCulture,
                        System.Globalization.DateTimeStyles.None, out var day)) continue;
                if (day.Date >= cutoff) continue;
                var images = new HashSet<string>();
                foreach (var line in File.ReadLines(file, Encoding.UTF8))
                {
                    if (string.IsNullOrWhiteSpace(line)) continue;
                    try
                    {
                        var ev = JsonSerializer.Deserialize<HistoryEvent>(line, JsonOpts);
                        if (ev?.ImageFile != null) images.Add(ev.ImageFile);
                    }
                    catch { /* 壊れた行は読み飛ばす */ }
                }
                foreach (var img in images)
                {
                    // 名前だけを取り出して、img の中だけを消す
                    // （記録の中に「..\」などがあっても、保存先の外は消さない）
                    var safeName = Path.GetFileName(img);
                    if (safeName.Length == 0) continue;
                    try { File.Delete(Path.Combine(ImgDir, safeName)); } catch { }
                }
                try { File.Delete(file); } catch { }
            }
        }
        catch { /* 掃除の失敗で本体を落とさない */ }
    }

    /// <summary>記録のファイルを1行ずつ読む。読んでいる間も記録を書き足せるように開く
    /// （普通に開くと、ちょうどその時に来た記録が書けずに抜けてしまうため）。</summary>
    private static IEnumerable<string> Lines(string path)
    {
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        while (reader.ReadLine() is { } line) yield return line;
    }

    /// <summary>集計に使う所だけを読むための形</summary>
    private sealed class Stamp
    {
        public DateTime Time { get; set; }
        public EventKind Kind { get; set; }
        public string AppName { get; set; } = "";
    }

    /// <summary>全部の日の件数を集計する（タイムラインの日付の一覧用）。</summary>
    public static DayTally Tally()
    {
        var tally = new DayTally();
        foreach (var file in AllLogFiles())
        {
            try
            {
                foreach (var line in Lines(file))
                {
                    if (string.IsNullOrWhiteSpace(line)) continue;
                    try
                    {
                        if (JsonSerializer.Deserialize<Stamp>(line, JsonOpts) is { } s) tally.Add(s.Time, s.AppName, s.Kind);
                    }
                    catch { /* 壊れた行は読み飛ばす */ }
                }
            }
            catch { /* 読めないファイルは読み飛ばす */ }
        }
        return tally;
    }

    public static List<HistoryEvent> LoadDay(DateTime day)
    {
        var result = new List<HistoryEvent>();
        var path = LogPathFor(day);
        if (!File.Exists(path)) return result;
        foreach (var line in Lines(path))
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            try
            {
                var ev = JsonSerializer.Deserialize<HistoryEvent>(line, JsonOpts);
                if (ev != null) result.Add(ev);
            }
            catch { /* 壊れた行は読み飛ばす */ }
        }
        return result;
    }

    /// <summary>保存してある全部の日のファイル（yyyy-MM-dd.jsonl だけ）。</summary>
    public static List<string> AllLogFiles()
    {
        try
        {
            return Directory.GetFiles(LogDir, "*.jsonl")
                .Where(f => DateTime.TryParseExact(Path.GetFileNameWithoutExtension(f),
                    "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.None, out _))
                .OrderBy(f => f, StringComparer.Ordinal)
                .ToList();
        }
        catch { return new List<string>(); }
    }

    /// <summary>保存してある全部の日の記録（「まとめて削除」の集計に使う）。</summary>
    public static List<HistoryEvent> LoadAll()
    {
        var result = new List<HistoryEvent>();
        foreach (var file in AllLogFiles())
        {
            try
            {
                foreach (var line in Lines(file))
                {
                    if (string.IsNullOrWhiteSpace(line)) continue;
                    try
                    {
                        var ev = JsonSerializer.Deserialize<HistoryEvent>(line, JsonOpts);
                        if (ev != null) result.Add(ev);
                    }
                    catch { /* 壊れた行は読み飛ばす */ }
                }
            }
            catch { /* 読めないファイルは読み飛ばす */ }
        }
        return result;
    }

    /// <summary>条件に当てはまる記録の件数（「まとめて削除」の表示用）。</summary>
    public static bool EraseFilterAccepts(HistoryEvent ev, IReadOnlySet<string> apps,
        IReadOnlySet<EventKind> kinds, DateTime? from, DateTime? until, DateTime cutoff) =>
        (apps.Count == 0 || apps.Contains(ev.AppName))
        && (kinds.Count == 0 || kinds.Contains(ev.Kind))
        && (from == null || ev.Time >= from.Value)
        && (until == null || ev.Time < until.Value)
        && ev.Time < cutoff;

    /// <summary>
    /// 条件と期間の両方に当てはまる記録と、その画像を消す。消した件数を返す。
    /// 条件が「すべて」で全期間の時だけ、読めない行と、記録から外れて
    /// 残っていた画像（削除を始めた時刻より前の物）も消す。
    /// cutoff より後の記録は消さない（確認した後に増えた記録を守るため）。
    /// 書き換えは、別のファイルに書き終えてから入れ替える。
    /// 削除の間、記録の追加は待たせる（終わってから書かれる）。
    /// </summary>
    public static int Erase(IReadOnlySet<string> apps, IReadOnlySet<EventKind> kinds,
        DateTime? from, DateTime? until, DateTime cutoff)
    {
        var isPartial = apps.Count > 0 || kinds.Count > 0 || from != null || until != null;
        var erased = 0;
        lock (Gate)
        {
            foreach (var file in AllLogFiles())
            {
                var kept = new List<string>();
                var keptImages = new HashSet<string>();
                var hitImages = new HashSet<string>();
                var hits = 0;
                try
                {
                    foreach (var line in File.ReadLines(file, Encoding.UTF8))
                    {
                        if (string.IsNullOrWhiteSpace(line)) continue;
                        HistoryEvent? ev = null;
                        try { ev = JsonSerializer.Deserialize<HistoryEvent>(line, JsonOpts); }
                        catch { /* 読めない行 */ }
                        if (ev == null)
                        {
                            if (isPartial) kept.Add(line);
                            continue;
                        }
                        if (EraseFilterAccepts(ev, apps, kinds, from, until, cutoff))
                        {
                            hits++;
                            if (ev.ImageFile != null) hitImages.Add(ev.ImageFile);
                        }
                        else
                        {
                            kept.Add(line);
                            if (ev.ImageFile != null) keptImages.Add(ev.ImageFile);
                        }
                    }
                }
                catch { continue; /* 読めないファイルは触らない */ }

                if (hits > 0)
                {
                    if (kept.Count == 0)
                    {
                        try { File.Delete(file); } catch { }
                    }
                    else
                    {
                        var tmp = file + ".tmp";
                        File.WriteAllLines(tmp, kept, Encoding.UTF8);
                        File.Move(tmp, file, overwrite: true);
                    }
                    erased += hits;
                }
                foreach (var img in hitImages.Except(keptImages))
                {
                    var safeName = Path.GetFileName(img);
                    if (safeName.Length == 0) continue;
                    try { File.Delete(Path.Combine(ImgDir, safeName)); } catch { }
                }
            }
            if (!isPartial)
            {
                // 記録から外れて残っていたクリック画像も消す
                // （削除を始めた時刻より前に作られた物だけ）
                try
                {
                    foreach (var img in Directory.GetFiles(ImgDir, "click-*.png"))
                    {
                        try
                        {
                            if (File.GetCreationTime(img) < cutoff) File.Delete(img);
                        }
                        catch { }
                    }
                }
                catch { }
            }
        }
        return erased;
    }
}
