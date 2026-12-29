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
}
