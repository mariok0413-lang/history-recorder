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
return failed;
