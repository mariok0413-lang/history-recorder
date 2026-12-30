using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json.Nodes;

namespace HistoryRecorder;

/// <summary>入手できるアップデートの情報。</summary>
public sealed class UpdateInfo
{
    public required Version Version { get; init; }
    public required string Tag { get; init; }
    public required string SetupUrl { get; init; }
    /// <summary>Setup の SHA-256（16進・小文字）。リリースの digest から取る。</summary>
    public required string Sha256 { get; init; }
}

/// <summary>
/// アップデートの確認と入れ替え。確認は GitHub のリリースを読むだけ
/// （何も送らない）。入れ替えは、落とした Setup の SHA-256 が
/// リリースの digest と一致した時だけ進める（Mac版と共通の決め）。
/// </summary>
public static class Updater
{
    private const string ReleasesApi =
        "https://api.github.com/repos/mariok0413-lang/history-recorder/releases?per_page=30";
    private const string DownloadPrefix =
        "https://github.com/mariok0413-lang/history-recorder/releases/download/";

    public static Version CurrentVersion =>
        typeof(Updater).Assembly.GetName().Version ?? new Version(0, 0, 0);

    public static string CurrentVersionText
    {
        get
        {
            var v = CurrentVersion;
            return $"{v.Major}.{v.Minor}.{v.Build}";
        }
    }

    /// <summary>新しいバージョンがあるか確認する。無い時は null。
    /// 接続できない等の失敗は例外にする（呼び出し側で扱いを分ける）。</summary>
    public static async Task<UpdateInfo?> CheckAsync()
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("HistoryRecorder");
        http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        var json = await http.GetStringAsync(ReleasesApi);
        var root = JsonNode.Parse(json) as JsonArray;
        if (root == null) return null;

        var current = CurrentVersion;
        var stableOnly = current.Major >= 1; // 1.0 以降は正式版だけ知らせる
        UpdateInfo? best = null;
        foreach (var node in root)
        {
            if (node is not JsonObject rel) continue;
            if (rel["draft"]?.GetValue<bool>() == true) continue;
            var tag = rel["tag_name"]?.GetValue<string>() ?? "";
            // Windows版は v で始まるタグだけ（mac-v は Mac版の物）
            if (!tag.StartsWith("v") || tag.StartsWith("mac-")) continue;
            if (!Version.TryParse(tag[1..], out var version)) continue;
            if (version <= current) continue;
            if (stableOnly && rel["prerelease"]?.GetValue<bool>() == true) continue;
            if (best != null && version <= best.Version) continue;
            if (rel["assets"] is not JsonArray assets) continue;
            foreach (var a in assets)
            {
                if (a is not JsonObject asset) continue;
                var name = asset["name"]?.GetValue<string>() ?? "";
                if (!name.EndsWith("Setup.exe", StringComparison.OrdinalIgnoreCase)) continue;
                var url = asset["browser_download_url"]?.GetValue<string>() ?? "";
                if (!url.StartsWith(DownloadPrefix, StringComparison.Ordinal)) continue;
                var digest = asset["digest"]?.GetValue<string>() ?? "";
                // digest が無い物は入れ替えない（確かめようがないため）
                if (!digest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase)) continue;
                best = new UpdateInfo
                {
                    Version = version,
                    Tag = tag,
                    SetupUrl = url,
                    Sha256 = digest["sha256:".Length..].ToLowerInvariant()
                };
            }
        }
        return best;
    }

    /// <summary>Setup を落として SHA-256 を確かめ、起動する。
    /// アプリ本体の終了は呼び出し側が行う。失敗したら false。</summary>
    public static async Task<bool> DownloadVerifyAndLaunchAsync(UpdateInfo info)
    {
        var dir = Path.Combine(Store.RootDir, "update");
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "HistoryRecorder-Setup.exe");
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromMinutes(5) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("HistoryRecorder");
            await using (var src = await http.GetStreamAsync(info.SetupUrl))
            await using (var dst = File.Create(path))
            {
                await src.CopyToAsync(dst);
            }
            string actual;
            await using (var fs = File.OpenRead(path))
            {
                var hash = await SHA256.HashDataAsync(fs);
                actual = Convert.ToHexString(hash).ToLowerInvariant();
            }
            if (!string.Equals(actual, info.Sha256, StringComparison.OrdinalIgnoreCase))
            {
                try { File.Delete(path); } catch { }
                return false;
            }
            // 確かめたファイルを、書き込み禁止の共有で開いたまま起動する
            // （起動する物が、確かめた物そのものになるように）
            var hold = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            try
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
                {
                    FileName = path,
                    Arguments = "/update",
                    UseShellExecute = true
                });
            }
            finally
            {
                // 起動の受け渡しが済んだら手放す
                _ = Task.Delay(3000).ContinueWith(_ => hold.Dispose());
            }
            return true;
        }
        catch
        {
            return false;
        }
    }
}
