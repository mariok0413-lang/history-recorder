using System.Drawing;
using System.Runtime.InteropServices;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Input.Platform;
using Avalonia.Platform.Storage;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>
/// 記録の本体。マウス／キーボードのフック、クリップボードの監視、
/// 前面アプリの切り替え検知をまとめて、HistoryEvent を流す。
/// キーボードは「貼り付けの組み合わせ（Ctrl+V / Shift+Insert）」だけを見て、
/// それ以外の入力内容は一切記録しない。
/// </summary>
public sealed class Recorder : IDisposable
{
    private readonly IClipboard _clipboard;
    private IntPtr _mouseHook = IntPtr.Zero;
    private IntPtr _keyboardHook = IntPtr.Zero;
    // フックのコールバックは GC されないようフィールドで保持する
    private Native.HookProc? _mouseProc;
    private Native.HookProc? _keyboardProc;
    private DispatcherTimer? _clipTimer;
    private DispatcherTimer? _appTimer;
    private uint _lastClipSeq;
    private ForegroundInfo? _lastFg;
    private string _lastAppKey = "";
    private string _lastCopiedSummary = "";
    private DateTime _lastClickShot = DateTime.MinValue;

    public bool IsRecording { get; private set; }
    public event Action<HistoryEvent>? OnEvent;

    private static readonly string[] PasswordManagers =
    {
        "1password", "keepass", "bitwarden", "lastpass",
        "dashlane", "enpass", "roboform", "nordpass", "keeper"
    };

    private const string OwnProcess = "HistoryRecorder";

    /// <summary>「ボタン以外のクリックも記録」が切の時に記録する部品の種類。</summary>
    private static readonly HashSet<string> ClickableTypes = new()
    {
        "Button", "Hyperlink", "ListItem", "MenuItem", "TabItem",
        "CheckBox", "RadioButton", "TreeItem", "DataItem", "SplitButton", "ComboBox"
    };

    public Recorder(IClipboard clipboard) => _clipboard = clipboard;

    private static bool IsPasswordManager(string processName)
    {
        var p = processName.ToLowerInvariant();
        return PasswordManagers.Any(m => p.Contains(m));
    }

    // 自分自身は、名前ではなくプロセスIDで見分ける
    // （HistoryRecorder (1).exe のようにファイル名が変わったコピーでも記録しない）
    private static bool IsExcluded(ForegroundInfo fg) =>
        fg.ProcessId == Environment.ProcessId ||
        fg.ProcessName == OwnProcess ||
        IsPasswordManager(fg.ProcessName) ||
        AppSettings.IsUserExcluded(fg.ProcessName) ||
        IsOwnShellUi(fg);

    // 自分のジャンプリストなど、Windows側の仕組み（ShellExperienceHost）が
    // 出す自分の画面も記録しない。タイトルに自分の名前が入っている時だけ
    // 外すので、スタートメニュー等の他の画面は今まで通り記録する。
    private static bool IsOwnShellUi(ForegroundInfo fg) =>
        fg.ProcessName == "ShellExperienceHost" &&
        fg.WindowTitle.Contains(OwnProcess);

    public void Start()
    {
        if (IsRecording) return;
        IsRecording = true;
        _lastFg = null;
        _lastClipSeq = Native.GetClipboardSequenceNumber();

        _mouseProc = MouseHookCallback;
        _keyboardProc = KeyboardHookCallback;
        var hMod = Native.GetModuleHandle(null);
        _mouseHook = Native.SetWindowsHookEx(Native.WH_MOUSE_LL, _mouseProc, hMod, 0);
        _keyboardHook = Native.SetWindowsHookEx(Native.WH_KEYBOARD_LL, _keyboardProc, hMod, 0);

        _clipTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        _clipTimer.Tick += async (_, _) =>
        {
            var fg = Native.GetForeground();
            // アプリが切り替わった直後は、まず「切り替わる前のアプリ」の分として
            // 確かめる。パスワード管理アプリでコピーしてすぐ別のアプリに移った
            // 場合に、移った先のコピーとして記録してしまうのを防ぐため。
            if (_lastFg != null && fg.ProcessId != _lastFg.ProcessId
                && !string.IsNullOrEmpty(_lastFg.ProcessName))
            {
                await CheckClipboardAsync(_lastFg);
            }
            _lastFg = fg;
            await CheckClipboardAsync(fg);
        };
        _clipTimer.Start();

        _appTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(800) };
        _appTimer.Tick += (_, _) => CheckForegroundApp();
        _appTimer.Start();
    }

    public void Stop()
    {
        if (!IsRecording) return;
        IsRecording = false;
        _clipTimer?.Stop();
        _appTimer?.Stop();
        if (_mouseHook != IntPtr.Zero) Native.UnhookWindowsHookEx(_mouseHook);
        if (_keyboardHook != IntPtr.Zero) Native.UnhookWindowsHookEx(_keyboardHook);
        _mouseHook = _keyboardHook = IntPtr.Zero;
    }

    public void Dispose() => Stop();

    private void Emit(HistoryEvent ev) => OnEvent?.Invoke(ev);

    // ---------- 前面アプリの切り替え ----------
    private void CheckForegroundApp()
    {
        var fg = Native.GetForeground();
        if (string.IsNullOrEmpty(fg.ProcessName) || IsExcluded(fg)) return;
        var key = fg.ProcessName + "|" + fg.WindowTitle;
        if (key == _lastAppKey) return;
        _lastAppKey = key;
        Emit(new HistoryEvent
        {
            Time = DateTime.Now,
            Kind = EventKind.AppSwitch,
            AppName = fg.ProcessName,
            WindowTitle = fg.WindowTitle,
            Summary = fg.WindowTitle
        });
    }

    // ---------- クリップボード（コピー） ----------
    private async Task CheckClipboardAsync(ForegroundInfo fg)
    {
        var seq = Native.GetClipboardSequenceNumber();
        if (seq == _lastClipSeq) return;
        _lastClipSeq = seq;

        if (IsExcluded(fg) || !AppSettings.RecordCopy)
        {
            // 記録しなかったコピーは、貼り付けの時に前のコピーの内容が
            // 付かないよう、控えを空にする
            _lastCopiedSummary = "";
            return;
        }

        try
        {
            // 「記録しないで」という印の付いたコピーは中身を読まない
            var formats = await _clipboard.GetFormatsAsync();
            if (formats != null)
            {
                if (formats.Contains("ExcludeClipboardContentFromMonitorProcessing"))
                {
                    _lastCopiedSummary = "";
                    return;
                }
                if (formats.Contains("CanIncludeInClipboardHistory"))
                {
                    var raw = await _clipboard.GetDataAsync("CanIncludeInClipboardHistory") as byte[];
                    // 印があるのに中身が読めなかった時も、迷ったら記録しない側にする
                    if (raw is not { Length: >= 4 } || BitConverter.ToUInt32(raw, 0) == 0)
                    {
                        _lastCopiedSummary = "";
                        return;
                    }
                }
            }

            var text = await _clipboard.GetTextAsync();
            if (!string.IsNullOrEmpty(text))
            {
                var firstLine = text.Replace("\r\n", "\n").Split('\n')[0];
                var summary = firstLine.Length > 60 ? firstLine[..60] + "…" : firstLine;
                _lastCopiedSummary = summary;
                Emit(new HistoryEvent
                {
                    Time = DateTime.Now,
                    Kind = EventKind.Copy,
                    AppName = fg.ProcessName,
                    WindowTitle = fg.WindowTitle,
                    Summary = summary,
                    Detail = text.Length > 4000 ? text[..4000] + "\n…（以下省略）" : text
                });
                return;
            }
            var files = await _clipboard.GetDataAsync(DataFormats.Files);
            if (files is IEnumerable<IStorageItem> items)
            {
                var paths = items.Select(i => i.Path.LocalPath).Where(p => !string.IsNullOrEmpty(p)).ToList();
                if (paths.Count > 0)
                {
                    _lastCopiedSummary = string.Join(", ", paths.Select(Path.GetFileName));
                    Emit(new HistoryEvent
                    {
                        Time = DateTime.Now,
                        Kind = EventKind.Copy,
                        AppName = fg.ProcessName,
                        WindowTitle = fg.WindowTitle,
                        Summary = paths.Count == 1
                            ? $"ファイル：{Path.GetFileName(paths[0])}"
                            : $"ファイル {paths.Count} 件",
                        Detail = string.Join("\n", paths)
                    });
                }
            }
        }
        catch { /* クリップボードが他アプリに掴まれている時などは読み飛ばす */ }
    }

    // ---------- クリック ----------
    private IntPtr MouseHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && wParam == (IntPtr)Native.WM_LBUTTONDOWN)
        {
            try
            {
                var data = Marshal.PtrToStructure<Native.MsLlHookStruct>(lParam);
                var pt = data.Pt;
                var fg = Native.GetForeground();
                if (AppSettings.RecordClick && !IsExcluded(fg))
                {
                    var now = DateTime.Now;
                    var doShot = now - _lastClickShot > TimeSpan.FromMilliseconds(350);
                    if (doShot) _lastClickShot = now;
                    Task.Run(() =>
                    {
                        var element = Native.ElementAtPoint(pt);
                        // 押した場所の部品を持っているアプリも調べる。
                        // 除く相手の画面を押した時は、記録も画像も残さない
                        // （前面のアプリだけで判断すると、取りこぼすため）。
                        if (element != null && !string.IsNullOrEmpty(element.ProcessName)
                            && (IsPasswordManager(element.ProcessName)
                                || AppSettings.IsUserExcluded(element.ProcessName)
                                || element.ProcessName == OwnProcess))
                        {
                            return;
                        }
                        var type = element?.ControlType ?? "";
                        // 通常は、ボタン・項目・リンクなどだけを記録する
                        if (!AppSettings.RecordAllClicks && !ClickableTypes.Contains(type)) return;
                        // 文字を入力する所は、名前を読まない
                        var name = type is "Edit" or "Document" ? "" : element?.Name ?? "";
                        string? image = null;
                        if (doShot) image = Native.CaptureWithTarget(pt, element);
                        var ev = new HistoryEvent
                        {
                            Time = now,
                            Kind = EventKind.Click,
                            AppName = fg.ProcessName,
                            WindowTitle = fg.WindowTitle,
                            Summary = !string.IsNullOrWhiteSpace(name)
                                ? $"「{name}」をクリック"
                                : "クリック",
                            Detail = name,
                            ElementName = string.IsNullOrEmpty(name) ? null : name,
                            ImageFile = image
                        };
                        Dispatcher.UIThread.Post(() => Emit(ev));
                    });
                }
            }
            catch { /* フック内で例外を出さない */ }
        }
        return Native.CallNextHookEx(_mouseHook, nCode, wParam, lParam);
    }

    // ---------- 貼り付け（キーの組み合わせだけを見る） ----------
    private IntPtr KeyboardHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && (wParam == (IntPtr)Native.WM_KEYDOWN || wParam == (IntPtr)Native.WM_SYSKEYDOWN))
        {
            try
            {
                var data = Marshal.PtrToStructure<Native.KbLlHookStruct>(lParam);
                var isPaste =
                    (data.VkCode == Native.VK_V && Native.IsKeyDown(Native.VK_CONTROL)) ||
                    (data.VkCode == Native.VK_INSERT && Native.IsKeyDown(Native.VK_SHIFT));
                if (isPaste && AppSettings.RecordPaste)
                {
                    var fg = Native.GetForeground();
                    if (!IsExcluded(fg))
                    {
                        Emit(new HistoryEvent
                        {
                            Time = DateTime.Now,
                            Kind = EventKind.Paste,
                            AppName = fg.ProcessName,
                            WindowTitle = fg.WindowTitle,
                            Summary = string.IsNullOrEmpty(_lastCopiedSummary)
                                ? "貼り付け"
                                : $"貼り付け：{_lastCopiedSummary}",
                            Detail = _lastCopiedSummary
                        });
                    }
                }
            }
            catch { }
        }
        return Native.CallNextHookEx(_keyboardHook, nCode, wParam, lParam);
    }
}
