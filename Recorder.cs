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
    private DateTime _cutPendingUntil = DateTime.MinValue;
    private string _cutPendingApp = "";
    private uint _cutBaseSeq;
    private readonly SemaphoreSlim _clipGate = new(1, 1);
    private Point? _dragStart;

    /// <summary>押した1回ごとの、部品を調べる処理の入れ物。
    /// 続けて別の場所を押しても、取り違えないようにする
    /// （共用の変数だと、除く相手の確認を通り抜ける恐れがあるため）。</summary>
    private sealed class PressContext
    {
        public PressContext(Point pt) => Pt = pt;
        public Point Pt { get; }
        public ElementInfo? Element;
        /// <summary>押した場所の名前（窓の題名。デスクトップなら「デスクトップ」）。
        /// 離した後だと窓が動いたり閉じたりしているため、押した時に取る。</summary>
        public string FromPlace = "";
        public volatile bool Ready;
    }

    /// <summary>その場所の名前：デスクトップは「デスクトップ」、
    /// それ以外はその場所にある窓の題名（エクスプローラーならフォルダ名）。
    /// 題名に打った文字が出るアプリ（メモ帳など）の場所では、題名を
    /// 残さず空にする（GetForeground と同じ決め）。</summary>
    private static string PlaceNameAt(Point pt)
    {
        var (title, cls) = Native.WindowInfoAtPoint(pt);
        if (cls is "Progman" or "WorkerW") return "デスクトップ";
        var owner = Native.WindowOwnerProcessName(pt);
        if (Native.IsTitleHiddenProcess(owner)) return "";
        return title;
    }

    private PressContext? _pressCtx;
    private PressContext? _dragCtx;
    private static readonly HashSet<string> DraggableTypes = new() { "ListItem", "DataItem", "TreeItem" };
    private string _lastAppKey = "";
    private string _lastCopiedSummary = "";
    /// <summary>最後にコピー／切り取りした物の詳細の全文。貼り付けの記録の
    /// 詳細には、要約ではなくこちらを使う（Mac版と共通）。</summary>
    private string _lastCopiedDetail = "";
    private DateTime _lastClickShot = DateTime.MinValue;

    public bool IsRecording { get; private set; }
    public event Action<HistoryEvent>? OnEvent;

    private static readonly string[] PasswordManagers =
    {
        "1password", "keepass", "bitwarden", "lastpass",
        "dashlane", "enpass", "roboform", "nordpass", "keeper"
    };

    private const string OwnProcess = "HistoryRecorder";

    /// <summary>「すべてのクリックを記録」が切の時に記録する部品の種類。</summary>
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

    /// <summary>近くに見えていても、クリックの画像に写さないアプリ（操作を記録しない相手と同じ）</summary>
    private static bool IsHiddenFromShots(int pid, string name, string title) =>
        IsExcluded(new ForegroundInfo { ProcessId = pid, ProcessName = name, WindowTitle = title });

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
        // 停止中にコピーした物が、再開後の貼り付けに付かないようにする
        // （Mac版で見つかった弱点と同じ形にならないよう、控えを空にする）
        _lastCopiedSummary = "";
        _lastCopiedDetail = "";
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
        _lastCopiedSummary = "";
        _lastCopiedDetail = "";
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

        // 処理中の時は抜けるが、番号は進めない（進めると、その変化を
        // 中身を見ないまま済ませたことになり、取りこぼすため）。
        // 次の機会に、もう一度見る。
        if (!await _clipGate.WaitAsync(0)) return;
        try
        {
            seq = Native.GetClipboardSequenceNumber();
            if (seq == _lastClipSeq) return;
            _lastClipSeq = seq;
            if (IsExcluded(fg))
            {
                // 記録しなかったコピーは、貼り付けの時に前のコピーの内容が
                // 付かないよう、控えを空にする
                _lastCopiedSummary = ""; _lastCopiedDetail = "";
                return;
            }

            // 「記録しないで」という印の付いたコピーは中身を読まない。
            // あわせて、ファイルの切り取りかどうか（Preferred DropEffect）も見る
            var cutByEffect = false;
            var formats = await _clipboard.GetFormatsAsync();
            if (formats != null)
            {
                if (formats.Contains("ExcludeClipboardContentFromMonitorProcessing"))
                {
                    _lastCopiedSummary = ""; _lastCopiedDetail = "";
                    return;
                }
                if (formats.Contains("CanIncludeInClipboardHistory"))
                {
                    var raw = await _clipboard.GetDataAsync("CanIncludeInClipboardHistory") as byte[];
                    // 印があるのに中身が読めなかった時も、迷ったら記録しない側にする
                    if (raw is not { Length: >= 4 } || BitConverter.ToUInt32(raw, 0) == 0)
                    {
                        _lastCopiedSummary = ""; _lastCopiedDetail = "";
                        return;
                    }
                }
                if (formats.Contains("Preferred DropEffect"))
                {
                    var raw = await _clipboard.GetDataAsync("Preferred DropEffect") as byte[];
                    // 2 = MOVE（切り取り）。右クリックの切り取りもこの印で分かる
                    if (raw is { Length: >= 4 } && BitConverter.ToUInt32(raw, 0) == 2) cutByEffect = true;
                }
            }

            // 切り取りの判定：ファイルは上の印、文字などはキーの印
            // （キーを押したアプリと同じで、印より後の変化の時だけ）
            var cutByKey = DateTime.Now <= _cutPendingUntil
                && seq != _cutBaseSeq
                && string.Equals(fg.ProcessName, _cutPendingApp, StringComparison.OrdinalIgnoreCase);
            var clipKind = cutByEffect || cutByKey ? EventKind.Cut : EventKind.Copy;
            if (clipKind == EventKind.Cut)
            {
                _cutPendingUntil = DateTime.MinValue;
                _cutPendingApp = "";
            }
            if (clipKind == EventKind.Copy && !AppSettings.RecordCopy) { _lastCopiedSummary = ""; _lastCopiedDetail = ""; return; }
            if (clipKind == EventKind.Cut && !AppSettings.RecordCut) { _lastCopiedSummary = ""; _lastCopiedDetail = ""; return; }

            var text = await _clipboard.GetTextAsync();
            if (!string.IsNullOrEmpty(text))
            {
                var firstLine = text.Replace("\r\n", "\n").Split('\n')[0];
                var summary = firstLine.Length > 60 ? firstLine[..60] + "…" : firstLine;
                _lastCopiedSummary = summary;
                _lastCopiedDetail = text.Length > 4000 ? text[..4000] + "\n…（以下省略）" : text;
                Emit(new HistoryEvent
                {
                    Time = DateTime.Now,
                    Kind = clipKind,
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
                    _lastCopiedDetail = string.Join("\n", paths);
                    Emit(new HistoryEvent
                    {
                        Time = DateTime.Now,
                        Kind = clipKind,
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
        finally { _clipGate.Release(); }
    }

    // ---------- クリック／ドラッグ&ドロップ ----------
    private IntPtr MouseHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && wParam == (IntPtr)Native.WM_LBUTTONDOWN)
        {
            try
            {
                var data = Marshal.PtrToStructure<Native.MsLlHookStruct>(lParam);
                var pt = data.Pt;
                _dragStart = pt;
                // 押した場所の部品は、この時点で1回だけ調べて持っておく
                // （クリックの記録と、ドラッグ&ドロップの判定で共用する。
                // 離した後に調べ直すと、別の物になっていることがあるため）。
                // 入れ物は押すたびに新しい物にする（取り違え防止）。
                var ctx = new PressContext(pt);
                _pressCtx = ctx;
                _dragCtx = ctx;
                Task.Run(() =>
                {
                    try
                    {
                        ctx.Element = Native.ElementAtPoint(pt);
                        ctx.FromPlace = PlaceNameAt(pt);
                    }
                    catch { }
                    ctx.Ready = true;
                });
                var fg = Native.GetForeground();
                // 押した瞬間のクリップボードの番号。メニューの「切り取り」の
                // 見分けに使う（切り取りが済んだ後の番号では見分けられない）
                var pressSeq = Native.GetClipboardSequenceNumber();
                if (AppSettings.RecordClick && !IsExcluded(fg))
                {
                    var now = DateTime.Now;
                    var doShot = now - _lastClickShot > TimeSpan.FromMilliseconds(350);
                    if (doShot) _lastClickShot = now;
                    var pressCtx = ctx;
                    Task.Run(() =>
                    {
                        // 部品は、この回に調べた物だけを使う
                        var waited = 0;
                        while (!pressCtx.Ready && waited < 300)
                        {
                            Thread.Sleep(15);
                            waited += 15;
                        }
                        var element = pressCtx.Element;
                        // 押した場所の持ち主を調べる。部品から取れなければ、
                        // その場所の窓から取る。除く相手なら記録も画像も残さない。
                        // 持ち主が最後まで分からない時は、画像を残さない
                        // （誰の画面か分からない物を写さないため）。
                        var owner = element?.ProcessName ?? "";
                        if (string.IsNullOrEmpty(owner)) owner = Native.WindowOwnerProcessName(pt);
                        if (!string.IsNullOrEmpty(owner)
                            && (IsPasswordManager(owner)
                                || AppSettings.IsUserExcluded(owner)
                                || owner == OwnProcess))
                        {
                            return;
                        }
                        var type = element?.ControlType ?? "";
                        // 通常は、ボタン・項目・リンクなどだけを記録する
                        if (!AppSettings.RecordAllClicks && !ClickableTypes.Contains(type)) return;
                        var rawName = element?.Name ?? "";
                        // 右クリックのメニューから「貼り付け」「切り取り」を
                        // 選んだ時は、クリックに加えてその操作も残す（Mac版と共通）。
                        // メニューの名前は打った文字ではないので、題名を残さない
                        // アプリ（メモ帳など）でも、名前を空にする前に見分ける
                        var isMenu = IsMenuCommand(element, owner);
                        var menuPaste = isMenu && MenuNameMatches(rawName, "貼り付け", "ペースト", "Paste");
                        var menuCut = isMenu && MenuNameMatches(rawName, "切り取り", "カット", "Cut");
                        // メニューの「切り取り」の印は、画像を写す前に付ける。
                        // 番号は押した瞬間の物を使う（切り取りが済んだ後の番号
                        // だと、直後のクリップボードの変化を見分けられない）
                        if (menuCut)
                        {
                            _cutPendingApp = fg.ProcessName;
                            _cutBaseSeq = pressSeq;
                            _cutPendingUntil = DateTime.Now.AddSeconds(2);
                        }
                        // 文字を入力する所は、名前を読まない。
                        // 題名に打った文字が出るアプリ（メモ帳など）でも、
                        // 部品の名前（タブの題名など）を残さない。
                        // メニューの項目名は打った文字ではないので、そのまま使う
                        var name = type is "Edit" or "Document" ? ""
                            : isMenu ? rawName
                            : Native.IsTitleHiddenProcess(owner) ? "" : rawName;
                        // タスクバーや切り替え画面（持ち主は explorer など）の
                        // ボタンの名前は、窓の題名そのもの。メモ帳などの題名
                        // （打った文字）が出ている時は残さない
                        if (name.Length > 0
                            && (owner is "explorer" or "ShellExperienceHost")
                            && ContainsTitleHiddenAppName(name))
                        {
                            name = "";
                        }
                        string? image = null;
                        if (doShot && !string.IsNullOrEmpty(owner)) image = Native.CaptureWithTarget(pt, element, IsHiddenFromShots);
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
                        if (menuPaste && AppSettings.RecordPaste)
                        {
                            var pasteEv = new HistoryEvent
                            {
                                Time = now,
                                Kind = EventKind.Paste,
                                AppName = fg.ProcessName,
                                WindowTitle = fg.WindowTitle,
                                Summary = string.IsNullOrEmpty(_lastCopiedSummary)
                                    ? "貼り付け"
                                    : $"貼り付け：{_lastCopiedSummary}",
                                Detail = _lastCopiedDetail
                            };
                            Dispatcher.UIThread.Post(() => Emit(pasteEv));
                        }
                    });
                }
                else if ((AppSettings.RecordPaste || AppSettings.RecordCut || AppSettings.RecordCopy) && !IsExcluded(fg))
                {
                    // クリックの記録が切でも、メニューの「貼り付け」「切り取り」は
                    // 残す（Mac版と共通）。クリック自体は残さない。
                    // コピーの記録だけが入の時もこの分岐に入るのは、メニューの
                    // 「切り取り」の印を付けるため。印が無いと、切り取りが
                    // 「コピー」として残ってしまう
                    var menuCtx = ctx;
                    Task.Run(() =>
                    {
                        var waited = 0;
                        while (!menuCtx.Ready && waited < 300)
                        {
                            Thread.Sleep(15);
                            waited += 15;
                        }
                        var element = menuCtx.Element;
                        if (element == null) return;
                        var owner = element.ProcessName ?? "";
                        if (string.IsNullOrEmpty(owner)) owner = Native.WindowOwnerProcessName(menuCtx.Pt);
                        if (!IsMenuCommand(element, owner)) return;
                        if (!string.IsNullOrEmpty(owner)
                            && (IsPasswordManager(owner)
                                || AppSettings.IsUserExcluded(owner)
                                || owner == OwnProcess))
                        {
                            return;
                        }
                        var rawName = element.Name ?? "";
                        if (MenuNameMatches(rawName, "切り取り", "カット", "Cut"))
                        {
                            // 印は、切り取りの記録が切でも付ける（付けないと
                            // コピーとして残るため）。記録するかどうかは、
                            // クリップボード側の判定で決まる
                            _cutPendingApp = fg.ProcessName;
                            _cutBaseSeq = pressSeq;
                            _cutPendingUntil = DateTime.Now.AddSeconds(2);
                        }
                        if (AppSettings.RecordPaste && MenuNameMatches(rawName, "貼り付け", "ペースト", "Paste"))
                        {
                            var pasteEv = new HistoryEvent
                            {
                                Time = DateTime.Now,
                                Kind = EventKind.Paste,
                                AppName = fg.ProcessName,
                                WindowTitle = fg.WindowTitle,
                                Summary = string.IsNullOrEmpty(_lastCopiedSummary)
                                    ? "貼り付け"
                                    : $"貼り付け：{_lastCopiedSummary}",
                                Detail = _lastCopiedDetail
                            };
                            Dispatcher.UIThread.Post(() => Emit(pasteEv));
                        }
                    });
                }
            }
            catch { /* フック内で例外を出さない */ }
        }
        if (nCode >= 0 && wParam == (IntPtr)Native.WM_LBUTTONUP && _dragStart is Point startPt)
        {
            _dragStart = null;
            try
            {
                var data = Marshal.PtrToStructure<Native.MsLlHookStruct>(lParam);
                var endPt = data.Pt;
                var dx = endPt.X - startPt.X;
                var dy = endPt.Y - startPt.Y;
                // 一定より動かして離した時だけ、ドラッグ&ドロップとして見る
                if (dx * dx + dy * dy >= 100 && AppSettings.RecordDragDrop)
                {
                    var fg = Native.GetForeground();
                    var dragCtx = _dragCtx;
                    Task.Run(() => HandleDragDrop(startPt, endPt, fg, dragCtx));
                }
            }
            catch { }
        }
        return Native.CallNextHookEx(_mouseHook, nCode, wParam, lParam);
    }

    /// <summary>
    /// ドラッグ&ドロップ：掴んだ項目（ファイルなどの一覧の項目）の名前を、
    /// 離した先のアプリの記録として1件だけ残す。ほかのアプリの中に
    /// 差し込んで読む方法は使わない（安全ソフトに止められるやり方のため）。
    /// ファイルでも文字でもリンクでもない物（ブラウザのタブなど）は残さない。
    /// </summary>
    private void HandleDragDrop(Point start, Point end, ForegroundInfo fgAtUp, PressContext? ctx)
    {
        // 掴んだ物は、その回に調べた物だけを使う（離した後に調べ直さない）
        var waited = 0;
        while (ctx != null && !ctx.Ready && waited < 300)
        {
            Thread.Sleep(15);
            waited += 15;
        }
        var startEl = ctx?.Element;
        if (startEl == null || string.IsNullOrWhiteSpace(startEl.Name)) return;
        if (!DraggableTypes.Contains(startEl.ControlType)) return;
        var startOwner = startEl.ProcessName;
        if (string.IsNullOrEmpty(startOwner)) startOwner = Native.WindowOwnerProcessName(start);
        // 掴んだ物の持ち主が分からない時は、記録しない
        if (string.IsNullOrEmpty(startOwner)) return;
        if (IsPasswordManager(startOwner)
            || AppSettings.IsUserExcluded(startOwner)
            || startOwner == OwnProcess)
        {
            return;
        }
        var dropEl = Native.ElementAtPoint(end);
        var dropOwner = dropEl?.ProcessName ?? "";
        if (string.IsNullOrEmpty(dropOwner)) dropOwner = Native.WindowOwnerProcessName(end);
        if (string.IsNullOrEmpty(dropOwner)) dropOwner = fgAtUp.ProcessName;
        if (string.IsNullOrEmpty(dropOwner)) return;
        if (IsPasswordManager(dropOwner)
            || AppSettings.IsUserExcluded(dropOwner)
            || dropOwner == OwnProcess)
        {
            return;
        }
        // 「どこから → どこへ」を出す（Mac版と共通の形）。
        // 行き先：離した場所の部品名は、フォルダと分かる時だけ使う
        // （ファイルの上に離すと、そのファイル名が行き先になってしまうため。
        // 運んだ物と同名の時と、拡張子のある名前の時は、窓の名前にする）。
        var toPlace = "";
        // フォルダかどうかは、まず項目の種類（ItemType）で見る。
        // 「ファイル フォルダー」のようなフォルダの表記ならフォルダ。
        // 種類が取れたのにフォルダでなければファイルなので、窓の名前にする。
        // 種類自体が取れない時だけ、拡張子の有無で見分ける（従来のやり方）。
        var looksFolder = false;
        if (dropEl != null && !string.IsNullOrEmpty(dropEl.ItemType))
            looksFolder = dropEl.ItemType.Contains("フォルダ");
        else if (dropEl != null)
            looksFolder = Path.GetExtension(dropEl.Name).Length == 0;
        if (dropEl != null && DraggableTypes.Contains(dropEl.ControlType)
            && !string.IsNullOrWhiteSpace(dropEl.Name)
            && string.Equals(dropOwner, "explorer", StringComparison.OrdinalIgnoreCase)
            && !string.Equals(dropEl.Name, startEl.Name, StringComparison.OrdinalIgnoreCase)
            && looksFolder)
        {
            toPlace = dropEl.Name;
        }
        else
        {
            toPlace = PlaceNameAt(end);
        }
        var fromPlace = ctx?.FromPlace ?? "";
        // 一覧に出す名前：エクスプローラーでは場所の名前（フォルダ名・
        // デスクトップ）、ほかのアプリではアプリ名だけにする
        // （窓の題名は長くなるので、詳細の中だけに出す）。
        var fromLabel = startOwner == "explorer" && !string.IsNullOrEmpty(fromPlace) ? fromPlace : startOwner;
        var toLabel = dropOwner == "explorer" && !string.IsNullOrEmpty(toPlace) ? toPlace : dropOwner;
        // 運んだ物の名前が長い時は36文字で切り、行き先が隠れないようにする
        var item = startEl.Name.Length > 36 ? startEl.Name[..36] + "…" : startEl.Name;
        // 「ファイル：」は、エクスプローラー／デスクトップからつかんだ時だけ付ける
        var prefix = startOwner == "explorer" ? "ファイル：" : "";
        var samePlace = string.Equals(startOwner, dropOwner, StringComparison.OrdinalIgnoreCase)
            && string.Equals(fromLabel, toLabel, StringComparison.OrdinalIgnoreCase);
        var summary = samePlace
            ? $"{prefix}{item}（{toLabel} の中）"
            : $"{prefix}{item}（{fromLabel} → {toLabel}）";
        var fromPart = string.IsNullOrEmpty(fromPlace) ? startOwner : $"{startOwner}「{fromPlace}」";
        var toPart = string.IsNullOrEmpty(toPlace) ? dropOwner : $"{dropOwner}「{toPlace}」";
        var detail = $"{startEl.Name}\n\nどこから：{fromPart}\nどこへ：{toPart}";
        // 動かした後の場所（「移した先：」の行）。エクスプローラー同士の
        // 移動の時だけ、行き先のフォルダにその名前のファイル／フォルダが
        // 実際にできたかで確かめる。確かめられない時は行を付けない
        // （取れないなら無理に足さない、が Mac版との約束）。
        if (string.Equals(startOwner, "explorer", StringComparison.OrdinalIgnoreCase)
            && string.Equals(dropOwner, "explorer", StringComparison.OrdinalIgnoreCase))
        {
            var arrived = ArrivedPath(end, dropEl, startEl.Name, toPlace);
            if (!string.IsNullOrEmpty(arrived)) detail += $"\n移した先：{arrived}";
        }
        var ev = new HistoryEvent
        {
            Time = DateTime.Now,
            Kind = EventKind.DragDrop,
            AppName = dropOwner,
            WindowTitle = dropOwner == fgAtUp.ProcessName ? fgAtUp.WindowTitle : "",
            Summary = summary,
            Detail = detail,
            ElementName = startEl.Name
        };
        Dispatcher.UIThread.Post(() => Emit(ev));
    }

    /// <summary>右クリックメニューの項目かどうか。昔のメニューの項目は
    /// MenuItem で返るが、Windows 11 の新しいメニューの項目は Button で
    /// 返る（持ち主は explorer）。どのアプリの Button でも認めると、
    /// 別の意味の「貼り付け」ボタンまで拾ってしまうため、Button は
    /// 持ち主が explorer の時だけメニューとして扱う。</summary>
    private static bool IsMenuCommand(ElementInfo? element, string owner) =>
        element != null
        && (element.ControlType == "MenuItem"
            || (element.ControlType == "Button"
                && string.Equals(owner, "explorer", StringComparison.OrdinalIgnoreCase)));

    /// <summary>ドラッグ&ドロップで動かした物が、行き先に実際にできたか。
    /// 行き先のフォルダ（離した場所の窓が開いているフォルダ。フォルダの
    /// 項目の上に離した時は、そのフォルダの中。デスクトップの時は
    /// デスクトップのフォルダ）の中に、同じ名前の物があるかを見る。
    /// 移動が終わるまで少し待つ。無ければ空（＝分からなかった）。</summary>
    private static string ArrivedPath(Point end, ElementInfo? dropEl, string itemName, string toPlace)
    {
        try
        {
            string dir;
            var (_, endCls) = Native.WindowInfoAtPoint(end);
            if (endCls is "Progman" or "WorkerW")
            {
                dir = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            }
            else
            {
                dir = Native.ExplorerFolderPathAtPoint(end);
                // フォルダの項目の上に離した時は、そのフォルダの中が行き先
                if (dir.Length > 0 && dropEl != null
                    && DraggableTypes.Contains(dropEl.ControlType)
                    && !string.IsNullOrWhiteSpace(dropEl.Name)
                    && string.Equals(dropEl.Name, toPlace, StringComparison.Ordinal)
                    && !string.Equals(dropEl.Name, itemName, StringComparison.OrdinalIgnoreCase))
                {
                    var sub = Path.Combine(dir, dropEl.Name);
                    if (Directory.Exists(sub)) dir = sub;
                }
            }
            if (dir.Length == 0) return "";
            var candidate = Path.Combine(dir, itemName);
            // 移動が済むまで少し待ってから確かめる（最大で約1.2秒）
            for (var i = 0; i < 6; i++)
            {
                if (File.Exists(candidate) || Directory.Exists(candidate)) return candidate;
                Thread.Sleep(200);
            }
        }
        catch { }
        return "";
    }

    /// <summary>メニューの項目名が、目的の操作かどうかを見る。
    /// 名前の後ろに「(P)」や「Ctrl+V」が付く形は拾うが、
    /// 「貼り付け先」のような別の言葉は拾わない。</summary>
    /// <summary>題名に打った文字が出るアプリの名前が、文字列の中に
    /// 含まれているか（タスクバーのボタンの名前などの判定に使う）。</summary>
    private static bool ContainsTitleHiddenAppName(string name) =>
        name.Contains("メモ帳") || name.Contains("付箋")
        || name.Contains("Notepad", StringComparison.OrdinalIgnoreCase)
        || name.Contains("Sticky Notes", StringComparison.OrdinalIgnoreCase);

    private static bool MenuNameMatches(string name, params string[] keywords)
    {
        var n = name.Trim();
        foreach (var k in keywords)
        {
            if (n.Equals(k, StringComparison.OrdinalIgnoreCase)) return true;
            if (n.Length > k.Length && n.StartsWith(k, StringComparison.OrdinalIgnoreCase))
            {
                var c = n[k.Length];
                if (c is '(' or '（' or '…') return true;
                if (char.IsWhiteSpace(c))
                {
                    var rest = n[(k.Length)..].TrimStart();
                    if (rest.StartsWith("Ctrl", StringComparison.OrdinalIgnoreCase)
                        || rest.StartsWith("(", StringComparison.Ordinal)) return true;
                }
            }
        }
        return false;
    }

    // ---------- 貼り付け（キーの組み合わせだけを見る） ----------
    private IntPtr KeyboardHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && (wParam == (IntPtr)Native.WM_KEYDOWN || wParam == (IntPtr)Native.WM_SYSKEYDOWN))
        {
            try
            {
                var data = Marshal.PtrToStructure<Native.KbLlHookStruct>(lParam);
                // 切り取りのキーを見たら印を付ける（次のクリップボードの変化が切り取り）。
                // 印を付ける前に、まだ処理していないクリップボードの変化を先に
                // 済ませておく（前のコピーを切り取りと間違えないため）。
                // 判定には、印を付けた時点の番号より後の変化だけを使う。
                var isCut =
                    (data.VkCode == Native.VK_X && Native.IsKeyDown(Native.VK_CONTROL)) ||
                    (data.VkCode == Native.VK_DELETE && Native.IsKeyDown(Native.VK_SHIFT));
                if (isCut)
                {
                    var fgNow = Native.GetForeground();
                    _ = CheckClipboardAsync(fgNow);
                    _cutPendingApp = fgNow.ProcessName;
                    _cutBaseSeq = Native.GetClipboardSequenceNumber();
                    _cutPendingUntil = DateTime.Now.AddSeconds(2);
                }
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
                            Detail = _lastCopiedDetail
                        });
                    }
                }
            }
            catch { }
        }
        return Native.CallNextHookEx(_keyboardHook, nCode, wParam, lParam);
    }
}
