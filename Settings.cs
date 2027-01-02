using System.Text.Json.Nodes;

namespace HistoryRecorder;

/// <summary>パネルを出す場所。画面の右端か、タスクトレイの近く。</summary>
public enum PanelPosition { Edge, Tray }

/// <summary>パネルの見た目。名前・並び・最初の値は Mac 版と同じ。</summary>
public enum AppTheme { System, Light, Dark, Contrast }

/// <summary>
/// アプリ側の設定。%AppData%\HistoryRecorder\settings.json に置く。
/// 記録データ（logs/img）とは別物で、記録の形式には触れない。
/// 項目と最初の値は Mac版と共通（2026-12-29 に決めた仕様）。
/// </summary>
public static class AppSettings
{
    private static string FilePath => Path.Combine(Store.RootDir, "settings.json");

    public static bool FirstRunNoticeShown { get; private set; }

    // 外観
    /// <summary>パネルの見た目（最初は、Windows の設定に合わせる）。</summary>
    public static AppTheme Theme { get; private set; } = AppTheme.System;

    // パネル
    /// <summary>右端にマウスを当ててパネルを出す。</summary>
    public static bool EdgeShow { get; private set; } = true;
    /// <summary>アイコンや開くキーで出した時の場所（最初は画面の端）。</summary>
    public static PanelPosition Position { get; private set; } = PanelPosition.Edge;
    /// <summary>端に出すまでの時間（ミリ秒）。300 / 500 / 1000 / 2000。</summary>
    public static int EdgeDelayMs { get; private set; } = 500;
    /// <summary>開くキー（Ctrl+Alt+H）を使う。</summary>
    public static bool UseHotkey { get; private set; } = true;
    /// <summary>開くキーの文字（H / F / D / Q）。Ctrl+Alt と組み合わせる。
    /// 片手で押しやすい組み合わせを選べるようにしたもの。</summary>
    public static string HotkeyLetter { get; private set; } = "H";
    /// <summary>一覧の時刻の見出しを何分ごとにまとめるか（1 / 5 / 10 / 30）。
    /// 最初の値は10分（Mac版と共通）。</summary>
    public static int GroupMinutes { get; private set; } = 10;

    /// <summary>記録の見せ方（最初はツリー）。次に開いた時も同じにする。</summary>
    public static HistoryLook Look { get; private set; } = HistoryLook.Tree;
    /// <summary>カレンダーの高さ。0 は最初の高さ</summary>
    public static double CalendarHeight { get; private set; }
    public static bool ShowTimeline => Look == HistoryLook.Timeline;

    /// <summary>縁をドラッグして決めたパネルの幅。0 は、中身に合わせて自動で変える（最初の値）。</summary>
    public static double PanelWidth { get; private set; } = 0;

    /// <summary>タイムラインの日付の一覧の幅。0 は、最初の幅。</summary>
    public static double DayListWidth { get; private set; } = 0;

    // アップデート
    /// <summary>新しいバージョンを自動で確認する（最初の値は入）。</summary>
    public static bool AutoUpdateCheck { get; private set; } = true;
    /// <summary>最後にアップデートを確認した時刻（UTC）。1日1回の判定に使う。</summary>
    public static DateTime LastUpdateCheckUtc { get; private set; } = DateTime.MinValue;

    // レビュー
    /// <summary>使い始めた日。2週間後の案内と、レビューに添える使用期間に使う。</summary>
    public static DateTime? FirstUse { get; private set; }
    /// <summary>2週間後の案内に答えたか。答えたら、二度と出さない。</summary>
    public static bool ReviewNoticeDone { get; private set; }

    // 記録する物
    public static bool RecordCopy { get; private set; } = true;
    public static bool RecordCut { get; private set; } = true;
    public static bool RecordPaste { get; private set; } = true;
    public static bool RecordClick { get; private set; } = true;
    public static bool RecordDragDrop { get; private set; } = true;
    /// <summary>ボタン以外のクリックも記録する（切が最初の値）。</summary>
    public static bool RecordAllClicks { get; private set; } = false;
    /// <summary>記録しないアプリ（プロセス名の一覧）。パスワード管理アプリの
    /// 記録しない決めは、これとは別に常に効く（設定では切れない）。</summary>
    public static List<string> ExcludedApps { get; private set; } = new();

    // 保存
    /// <summary>古い記録を自動で消す日数。0 = 消さない。</summary>
    public static int AutoDeleteDays { get; private set; } = 0;

    static AppSettings()
    {
        try
        {
            if (!File.Exists(FilePath)) return;
            var root = JsonNode.Parse(File.ReadAllText(FilePath)) as JsonObject;
            if (root == null) return;
            FirstRunNoticeShown = Bool(root, "FirstRunNoticeShown", false);
            Theme = Enum.TryParse<AppTheme>(root["Theme"]?.GetValue<string>(), out var theme) && Enum.IsDefined(theme) ? theme : AppTheme.System;
            EdgeShow = Bool(root, "EdgeShow", true);
            Position = Enum.TryParse<PanelPosition>(root["Position"]?.GetValue<string>(), out var position) && Enum.IsDefined(position) ? position : PanelPosition.Edge;
            EdgeDelayMs = Int(root, "EdgeDelayMs", 500);
            UseHotkey = Bool(root, "UseHotkey", true);
            if (root["HotkeyLetter"]?.GetValue<string>() is { Length: 1 } hl
                && hl[0] is 'H' or 'F' or 'D' or 'Q') HotkeyLetter = hl;
            var gm = Int(root, "GroupMinutes", 10);
            if (gm is 1 or 5 or 10 or 30) GroupMinutes = gm;
            Look = Enum.TryParse<HistoryLook>(root["Look"]?.GetValue<string>(), out var look) && Enum.IsDefined(look) ? look : HistoryLook.Tree;
            CalendarHeight = Math.Clamp(Int(root, "CalendarHeight", 0), 0, 5000);
            DayListWidth = Math.Clamp(Int(root, "DayListWidth", 0), 0, 5000);
            PanelWidth = Math.Clamp(Int(root, "PanelWidth", 0), 0, 5000);
            AutoUpdateCheck = Bool(root, "AutoUpdateCheck", true);
            if (root["LastUpdateCheckUtc"]?.GetValue<string>() is string luc
                && DateTime.TryParse(luc, System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.RoundtripKind, out var lucDt))
                LastUpdateCheckUtc = lucDt;
            if (DateTime.TryParseExact(root["FirstUse"]?.GetValue<string>(), "yyyy-MM-dd",
                System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out var first)) FirstUse = first;
            ReviewNoticeDone = Bool(root, "ReviewNoticeDone", false);
            RecordCopy = Bool(root, "RecordCopy", true);
            RecordCut = Bool(root, "RecordCut", true);
            RecordDragDrop = Bool(root, "RecordDragDrop", true);
            RecordPaste = Bool(root, "RecordPaste", true);
            RecordClick = Bool(root, "RecordClick", true);
            RecordAllClicks = Bool(root, "RecordAllClicks", false);
            AutoDeleteDays = Int(root, "AutoDeleteDays", 0);
            if (root["ExcludedApps"] is JsonArray arr)
            {
                ExcludedApps = arr.Select(n => n?.GetValue<string>() ?? "")
                    .Where(s => !string.IsNullOrWhiteSpace(s)).ToList();
            }
        }
        catch { /* 壊れていたら初期値で続ける */ }
    }

    private static bool Bool(JsonObject root, string key, bool fallback) =>
        root[key]?.GetValue<bool>() ?? fallback;

    private static int Int(JsonObject root, string key, int fallback) =>
        root[key]?.GetValue<int>() ?? fallback;

    private static void Save()
    {
        try
        {
            var root = new JsonObject
            {
                ["FirstRunNoticeShown"] = FirstRunNoticeShown,
                ["Theme"] = Theme.ToString(),
                ["EdgeShow"] = EdgeShow,
                ["Position"] = Position.ToString(),
                ["EdgeDelayMs"] = EdgeDelayMs,
                ["UseHotkey"] = UseHotkey,
                ["HotkeyLetter"] = HotkeyLetter,
                ["GroupMinutes"] = GroupMinutes,
                ["Look"] = Look.ToString(),
                ["CalendarHeight"] = (int)Math.Round(CalendarHeight),
                ["DayListWidth"] = (int)Math.Round(DayListWidth),
                ["PanelWidth"] = (int)Math.Round(PanelWidth),
                ["AutoUpdateCheck"] = AutoUpdateCheck,
                ["LastUpdateCheckUtc"] = LastUpdateCheckUtc.ToString("o", System.Globalization.CultureInfo.InvariantCulture),
                ["FirstUse"] = FirstUse?.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
                ["ReviewNoticeDone"] = ReviewNoticeDone,
                ["RecordCopy"] = RecordCopy,
                ["RecordCut"] = RecordCut,
                ["RecordDragDrop"] = RecordDragDrop,
                ["RecordPaste"] = RecordPaste,
                ["RecordClick"] = RecordClick,
                ["RecordAllClicks"] = RecordAllClicks,
                ["AutoDeleteDays"] = AutoDeleteDays,
                ["ExcludedApps"] = new JsonArray(ExcludedApps.Select(s => (JsonNode)s).ToArray()),
            };
            File.WriteAllText(FilePath, root.ToJsonString());
        }
        catch { /* 保存に失敗しても本体は続ける */ }
    }

    public static void MarkFirstRunNoticeShown()
    {
        FirstRunNoticeShown = true;
        Save();
    }

    public static void SetTheme(AppTheme v) { Theme = v; Save(); }
    public static void SetEdgeShow(bool v) { EdgeShow = v; Save(); }
    public static void SetPosition(PanelPosition v) { Position = v; Save(); }
    public static void SetEdgeDelayMs(int v) { EdgeDelayMs = v; Save(); }
    public static void SetUseHotkey(bool v) { UseHotkey = v; Save(); }
    public static void SetHotkeyLetter(string v) { HotkeyLetter = v; Save(); }
    public static void SetGroupMinutes(int v) { GroupMinutes = v; Save(); }
    public static void SetLook(HistoryLook v) { Look = v; Save(); }
    public static void SetCalendarHeight(double v) { CalendarHeight = v; Save(); }
    public static void SetDayListWidth(double v) { DayListWidth = v; Save(); }
    public static void SetPanelWidth(double v) { PanelWidth = v; Save(); }
    public static void SetAutoUpdateCheck(bool v) { AutoUpdateCheck = v; Save(); }
    public static void SetLastUpdateCheckUtc(DateTime v) { LastUpdateCheckUtc = v; Save(); }
    public static void SetFirstUse(DateTime v) { FirstUse = v; Save(); }
    public static void SetReviewNoticeDone() { ReviewNoticeDone = true; Save(); }
    public static void SetRecordCopy(bool v) { RecordCopy = v; Save(); }
    public static void SetRecordCut(bool v) { RecordCut = v; Save(); }
    public static void SetRecordDragDrop(bool v) { RecordDragDrop = v; Save(); }
    public static void SetRecordPaste(bool v) { RecordPaste = v; Save(); }
    public static void SetRecordClick(bool v) { RecordClick = v; Save(); }
    public static void SetRecordAllClicks(bool v) { RecordAllClicks = v; Save(); }
    public static void SetAutoDeleteDays(int v) { AutoDeleteDays = v; Save(); }

    public static void SetExcludedApps(IEnumerable<string> apps)
    {
        ExcludedApps = apps
            .Select(NormalizeAppName)
            .Where(s => s.Length > 0)
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();
        Save();
    }

    /// <summary>アプリ名の表記ゆれをそろえる（.exe を取り、大文字小文字は比べる時に無視）。</summary>
    public static string NormalizeAppName(string name)
    {
        var s = name.Trim();
        if (s.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) s = s[..^4];
        return s;
    }

    public static bool IsUserExcluded(string processName)
    {
        if (ExcludedApps.Count == 0) return false;
        var p = NormalizeAppName(processName);
        return ExcludedApps.Any(a => string.Equals(a, p, StringComparison.OrdinalIgnoreCase));
    }
}
