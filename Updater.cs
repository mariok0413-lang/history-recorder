using System.Net.Http;
using System.Security.Cryptography;

namespace HistoryRecorder;

/// <summary>
/// アップデートの確認と入れ替え。確認は GitHub のリリースを読むだけ
/// （何も送らない）。入れ替えは、落とした Setup の SHA-256 が
/// リリースの digest と一致した時だけ進める（Mac版と共通の決め）。
/// </summary>
public static class Updater
{
    private const string ReleasesApi =
        "https://api.github.com/repos/mariok0413-lang/history-recorder/releases?per_page=30";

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
        return UpdateList.Newest(json, CurrentVersion);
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
