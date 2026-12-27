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
                File.AppendAllText(LogPathFor(ev.Time), line + "\n", Encoding.UTF8);
            }
        }
        catch
        {
            // 記録の書き込み失敗で本体を落とさない
        }
    }

    public static List<HistoryEvent> LoadDay(DateTime day)
    {
        var result = new List<HistoryEvent>();
        var path = LogPathFor(day);
        if (!File.Exists(path)) return result;
        foreach (var line in File.ReadLines(path, Encoding.UTF8))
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
}
