using System.Net.Http;
using System.Text;
using System.Text.Json;

namespace HistoryRecorder;

/// <summary>アプリの中から送るレビュー。送るのはここにある物だけで、記録した履歴は含めない。
/// 項目・数え方・文言は Mac 版（Review.swift）と同じ。</summary>
public sealed record Review(int Stars, string Kind, string Message, int Months)
{
    public const int MaxLength = 200;
    public static readonly string[] Kinds = { "要望", "不具合", "感想" };

    /// <summary>レビューを受け取る場所（Google の表に1行足すだけの受け取り口）。Mac 版と同じ。</summary>
    public static string Endpoint { get; } =
#if REVIEW_TEST
        Environment.GetEnvironmentVariable("HISTORY_RECORDER_REVIEW_URL") ?? "";
#else
        "https://script.google.com/macros/s/AKfycbxxl5CUVODM65e2LZ6TKWd0Hg0KOlqve-z6Emlxt-QGobzWw3TdB3dC2tHnJgns4XeH/exec";
#endif

    public static bool IsAvailable => Endpoint.Length > 0;

    /// <summary>改行を1文字にそろえる。Mac 版と同じ数え方にするため。</summary>
    public static string Normalize(string? text) => (text ?? "").Replace("\r\n", "\n").Replace('\r', '\n');

    public static bool IsTooLong(string? text) => Normalize(text).Length > MaxLength;

    public string ToJson() => JsonSerializer.Serialize(new
    {
        app = "History Recorder", stars = Stars, kind = Kind, message = Normalize(Message).Trim(), months = Months, os = "Windows"
    });

    /// <summary>受け取る側の返事が「成功」か。</summary>
    public static bool Accepted(string reply)
    {
        try
        {
            using var json = JsonDocument.Parse(reply);
            return json.RootElement.ValueKind == JsonValueKind.Object
                && json.RootElement.TryGetProperty("ok", out var ok) && ok.ValueKind == JsonValueKind.True;
        }
        catch (JsonException) { return false; }
    }

    /// <summary>使い始めてから、まるまる何か月たったか。</summary>
    public static int MonthsBetween(DateTime start, DateTime now)
    {
        var months = (now.Year - start.Year) * 12 + now.Month - start.Month;
        if (start.Date.AddMonths(months) > now.Date) months--;
        return Math.Max(0, months);
    }

    /// <summary>感想をお願いする案内を出す時期か（使い始めてから2週間。画面では「半月」と書く）。</summary>
    public static bool IsNoticeDue(DateTime start, DateTime now) => (now.Date - start.Date).Days >= 14;

    /// <summary>使い始めた日。前からある記録の方が古ければ、そちらにする。</summary>
    public static DateTime FirstDay(DateTime? saved, DateTime? oldestLog, DateTime now) =>
        (saved ?? (oldestLog is { } old && old < now ? old : now)).Date;

    public async Task<bool> SendAsync()
    {
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
            using var body = new StringContent(ToJson(), Encoding.UTF8, "application/json");
            using var response = await http.PostAsync(Endpoint, body);
            return response.IsSuccessStatusCode && Accepted(await response.Content.ReadAsStringAsync());
        }
        catch { return false; } // つながらない時は、画面で知らせる
    }
}
