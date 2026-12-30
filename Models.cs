using System.Text.Json.Serialization;

namespace HistoryRecorder;

/// <summary>記録する操作の種類。</summary>
public enum EventKind
{
    AppSwitch,   // アプリ／ウィンドウが前面に来た
    Copy,        // コピー（クリップボードの変化）
    Paste,       // 貼り付け（Ctrl+V / Shift+Insert を検知）
    Click,       // マウスの左クリック
    FileCreated, // ファイルの作成（将来用）
    FileSaved,   // ファイルの保存（将来用）
    Cut,         // 切り取り（番号6。Mac版と共通）
    DragDrop     // ドラッグ&ドロップ（番号7。Mac版と共通）
}

public sealed class HistoryEvent
{
    public DateTime Time { get; set; }
    public EventKind Kind { get; set; }
    public string AppName { get; set; } = "";
    public string WindowTitle { get; set; } = "";
    /// <summary>一覧に出す短い要約（例：コピーした文字の先頭、ボタン名）。</summary>
    public string Summary { get; set; } = "";
    /// <summary>詳細（全文、ファイルの場所など）。</summary>
    public string Detail { get; set; } = "";
    /// <summary>クリック時の切り抜き画像（赤いターゲット付き）のファイル名。img フォルダ内。</summary>
    public string? ImageFile { get; set; }
    /// <summary>クリックした部品の名前（取れた場合）。</summary>
    public string? ElementName { get; set; }

    [JsonIgnore]
    public string KindLabel => Kind switch
    {
        EventKind.AppSwitch => "アプリ切替",
        EventKind.Copy => "コピー",
        EventKind.Paste => "貼り付け",
        EventKind.Click => "クリック",
        EventKind.FileCreated => "ファイル作成",
        EventKind.FileSaved => "ファイル保存",
        EventKind.Cut => "切り取り",
        EventKind.DragDrop => "ドラッグ&ドロップ",
        _ => Kind.ToString()
    };

    [JsonIgnore]
    public string DisplayLine
    {
        get
        {
            var head = $"{Time:HH:mm:ss}　{KindLabel}";
            return string.IsNullOrWhiteSpace(Summary) ? head : $"{head}　{Summary}";
        }
    }

    /// <summary>詳細が、文字ではなくファイルの場所（パスの並び）かどうか。
    /// パスの形をした文字のコピーは、文字として扱う（Mac版と共通の決め）。
    /// ファイルのコピー／切り取りは要約が「ファイル」から始まり、
    /// 貼り付けは、要約の中身と詳細の最初の行が食い違うことで見分ける。</summary>
    [JsonIgnore]
    public bool IsFilePathDetail
    {
        get
        {
            if (Kind is not (EventKind.Copy or EventKind.Cut or EventKind.Paste)) return false;
            var detail = Detail.Trim();
            if (detail.Length == 0) return false;
            var lines = detail.Replace("\r\n", "\n").Split('\n');
            if (lines.Any(l => !IsWindowsPath(l.Trim()))) return false;
            return Kind switch
            {
                EventKind.Copy or EventKind.Cut => Summary.StartsWith("ファイル"),
                EventKind.Paste => PasteContent != lines[0].Trim(),
                _ => false
            };
        }
    }

    /// <summary>貼り付けの要約から「貼り付け：」を取り除いた中身。</summary>
    [JsonIgnore]
    public string PasteContent =>
        Summary.StartsWith("貼り付け：") ? Summary["貼り付け：".Length..] : Summary;

    private static bool IsWindowsPath(string s) =>
        s.Length >= 3 && char.IsLetter(s[0]) && s[1] == ':' && (s[2] == '\\' || s[2] == '/')
        || s.StartsWith("\\\\");

    /// <summary>コピー・切り取り・貼り付けの詳細の一番下に出す行（Mac版と共通）。
    /// ファイルなら「場所：パス」、パスが無い物は「アプリ：アプリ名　題名」。
    /// どちらでもない時は null。</summary>
    [JsonIgnore]
    public (string Label, string Text)? Place
    {
        get
        {
            if (Kind is not (EventKind.Copy or EventKind.Cut or EventKind.Paste)) return null;
            if (IsFilePathDetail) return ("場所：", Detail.Trim());
            var names = new[] { AppName, WindowTitle }
                .Select(s => s.Trim()).Where(s => s.Length > 0).ToList();
            return names.Count > 0 ? ("アプリ：", string.Join("　", names)) : null;
        }
    }
}
