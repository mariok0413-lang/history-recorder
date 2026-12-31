using System.Text.Json;
using HistoryRecorder;

// アプリと同じ選び方（UpdateList.cs）を、作り物のリリース一覧で確かめる
const string Setup = "HistoryRecorder-Setup.exe", Update = "HistoryRecorder-Update.exe";
var failed = 0;

object Release(string tag, string[] files, bool draft = false, bool beta = false, string? digest = "sha256:AB", string? prefix = null) => new
{
    tag_name = tag, draft, prerelease = beta,
    assets = files.Select(name => new { name, digest, browser_download_url = $"{prefix ?? UpdateList.DownloadPrefix}{tag}/{name}" })
};

void Check(string what, string? expected, params object[] releases)
{
    var found = UpdateList.Newest(JsonSerializer.Serialize(releases), new Version(1, 2, 1, 0));
    var actual = found?.SetupUrl[UpdateList.DownloadPrefix.Length..];
    if (actual != expected) failed++;
    Console.WriteLine($"{(actual == expected ? "OK" : "NG")} {what}：{actual ?? "なし"}");
}

Check("更新専用のファイルを選ぶ", $"v1.2.2/{Update}", Release("v1.2.2", [Setup, Update]));
Check("無ければインストーラー", $"v1.2.2/{Setup}", Release("v1.2.2", [Setup]));
Check("一番新しい版", $"v1.10.0/{Update}", Release("v1.9.0", [Setup, Update]), Release("v1.10.0", [Setup, Update]), Release("v1.3.0", [Setup]));
Check("同じ版と古い版", null, Release("v1.2.1", [Setup, Update]), Release("v1.2.0", [Setup]));
Check("Mac版・下書き・β版", null, Release("mac-v2.0.0", [Update]), Release("v2.0.0", [Update], draft: true), Release("v2.0.0", [Update], beta: true));
Check("確かめられない物", null, Release("v2.0.0", [Setup, Update], digest: null), Release("v2.0.1", [Setup, Update], prefix: "https://example.com/"));
Check("空の一覧", null);

// レビュー：送る項目・文字数・使用期間（Mac版の ReviewTests.swift と同じ組み合わせ）
void Is(string what, bool ok)
{
    if (!ok) failed++;
    Console.WriteLine($"{(ok ? "OK" : "NG")} {what}");
}
using (var sent = JsonDocument.Parse(new Review(4, "不具合", "  = 遅い 😀\r\n2行目\n", 1).ToJson()))
{
    var root = sent.RootElement;
    Is("送るのは6つだけ", root.EnumerateObject().Select(p => p.Name).SequenceEqual(new[] { "app", "stars", "kind", "message", "months", "os" }));
    Is("中身", root.GetProperty("app").GetString() == "History Recorder" && root.GetProperty("stars").GetInt32() == 4
        && root.GetProperty("kind").GetString() == "不具合" && root.GetProperty("message").GetString() == "= 遅い 😀\n2行目" && root.GetProperty("months").GetInt32() == 1 && root.GetProperty("os").GetString() == "Windows");
}
var hundred = string.Concat(Enumerable.Repeat("😀", 100));
Is("200文字まで", !Review.IsTooLong(hundred) && Review.IsTooLong(hundred + "あ") && !Review.IsTooLong(null));
Is("返事", Review.Accepted("{\"ok\":true}") && !Review.Accepted("{\"ok\":false}") && !Review.Accepted("<html>") && !Review.Accepted("[]"));
DateTime Day(string text) => DateTime.Parse(text, System.Globalization.CultureInfo.InvariantCulture);
Is("案内は2週間後", !Review.IsNoticeDue(Day("2026-12-31"), Day("2027-01-13")) && Review.IsNoticeDue(Day("2026-12-31"), Day("2027-01-14"))
    && !Review.IsNoticeDue(Day("2027-01-31"), Day("2026-12-31")));
Is("使用期間", Review.MonthsBetween(Day("2026-12-31"), Day("2027-01-30")) == 0 && Review.MonthsBetween(Day("2026-12-31"), Day("2027-01-31")) == 1
    && Review.MonthsBetween(Day("2027-01-31"), Day("2027-02-27")) == 0 && Review.MonthsBetween(Day("2025-12-31"), Day("2026-12-31")) == 12
    && Review.MonthsBetween(Day("2027-01-31"), Day("2026-12-31")) == 0);
Is("使い始めた日", Review.FirstDay(null, null, Day("2026-12-31")) == Day("2026-12-31") && Review.FirstDay(null, Day("2026-11-01"), Day("2026-12-31")) == Day("2026-11-01")
    && Review.FirstDay(Day("2026-11-01"), Day("2026-12-31"), Day("2026-12-31")) == Day("2026-11-01"));
// 手で頼んだ時だけ：本物の受け取り口に、わざと受け取れない物（星0）を送り、断る返事が届くか。表には何も増えない
if (args.Contains("live"))
{
    using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
    using var body = new StringContent(new Review(0, "", "", 0).ToJson(), System.Text.Encoding.UTF8, "application/json");
    var reply = await (await http.PostAsync(Review.Endpoint, body)).Content.ReadAsStringAsync();
    Is($"本物の受け取り口の返事：{reply[..Math.Min(60, reply.Length)]}", reply == "{\"ok\":false}");
}
return failed;
