using System.Text.Json.Nodes;

namespace HistoryRecorder;

/// <summary>
/// アプリ側の小さな設定。%AppData%\HistoryRecorder\settings.json に置く。
/// 記録データ（logs/img）とは別物で、記録の形式には触れない。
/// </summary>
public static class AppSettings
{
    private static string FilePath => Path.Combine(Store.RootDir, "settings.json");

    public static bool FirstRunNoticeShown { get; private set; }

    static AppSettings()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var root = JsonNode.Parse(File.ReadAllText(FilePath)) as JsonObject;
                FirstRunNoticeShown = root?["FirstRunNoticeShown"]?.GetValue<bool>() ?? false;
            }
        }
        catch { /* 壊れていたら初期値で続ける */ }
    }

    public static void MarkFirstRunNoticeShown()
    {
        FirstRunNoticeShown = true;
        try
        {
            var root = new JsonObject { ["FirstRunNoticeShown"] = true };
            File.WriteAllText(FilePath, root.ToJsonString());
        }
        catch { /* 保存に失敗しても本体は続ける */ }
    }
}
