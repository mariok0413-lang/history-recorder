using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using Point = System.Drawing.Point;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Markup.Xaml;
using Avalonia.Media;
using Avalonia.Platform;
using Avalonia.Threading;
using Avalonia.VisualTree;

namespace HistoryRecorder;

/// <summary>
/// 画面右端のパネル。タイトルバーはなく、トレイアイコン・開くキー・右端に
/// マウスを当てる、のどれかで開く。パネルを閉じても記録は続く。
/// 開き方で閉じ方が変わる（Mac版と共通の仕様）：
/// ・端から出した時：マウスが離れるか、外を押すか、Esc でしまう
/// ・アイコンやキーで開いた時：外を押すか、Esc でしまう
/// ・固定中：外を押しても離れてもしまわない。Esc・アイコン・キーではしまう
/// </summary>
public partial class MainWindow : Window
{
    private enum OpenMode { Manual, Edge }

    private Recorder? _recorder;
    private DateTime _shownDay = DateTime.Today;
    private DispatcherTimer? _refreshTimer;
    private DispatcherTimer? _hideTimer;
    private bool _refreshQueued;
    private bool _pinned;
    private bool _allowClose;
    private OpenMode _openMode = OpenMode.Manual;
    /// <summary>設定かレビューの画面を開いているか</summary>
    private bool _settingsOpen;

    // ツリーと絞り込み
    private List<HistoryEvent> _dayEvents = new();
    private List<TreeNode> _displayRoots = new();
    /// <summary>一覧に出している日と、10分間だけの表示の時刻。変わった時だけ、枝の開き方を最初に戻す</summary>
    private (DateTime Day, int? Start)? _listed;
    private int _loadTurn;
    private readonly HashSet<string> _filterApps = new();
    private readonly HashSet<EventKind> _filterOps = new();
    private int? _filterFromMinutes;
    private int? _filterUntilMinutes;
    private string _filterListMode = ""; // "" / "app" / "op"
    private DateTime _lastCleanupDate = DateTime.MinValue;

    // アップデート
    private UpdateInfo? _availableUpdate;
    private string _updateDismissedTag = "";
    private bool _updateCheckRunning;
    private DispatcherTimer? _updateRetryTimer;

    // 端から出す・マウスが離れたらしまう（自分のフック）
    private Native.HookProc? _uiMouseProc;
    private IntPtr _uiMouseHook = IntPtr.Zero;
    private Point _cursor;
    private DateTime? _edgeSince;
    private DateTime? _outsideSince;
    private DispatcherTimer? _edgeTimer;
    private DispatcherTimer? _cleanupTimer;
    private Screen? _panelScreen;
    private bool _noActivate;
    private bool _wasVisible;
    private bool _edgeSuppressed;

    public event Action? RecordingStateChanged;
    public bool IsRecording => _recorder?.IsRecording ?? false;

    private HistoryList HistoryTreeEl => this.FindControl<HistoryList>("HistoryTree")!;
    private Control TreeLookEl => this.FindControl<Control>("TreeLook")!;
    private CardsView CardsEl => this.FindControl<CardsView>("CardsLook")!;
    private CalendarView CalendarEl => this.FindControl<CalendarView>("CalendarLook")!;
    private TimelineView TimelineEl => this.FindControl<TimelineView>("TimelineLook")!;
    private Border LookThumbEl => this.FindControl<Border>("LookThumb")!;
    private RadioButton TreeLookButtonEl => this.FindControl<RadioButton>("TreeLookButton")!;
    private RadioButton TimelineLookButtonEl => this.FindControl<RadioButton>("TimelineLookButton")!;
    private TextBlock DateLabelEl => this.FindControl<TextBlock>("DateLabel")!;
    private Button RecordToggleEl => this.FindControl<Button>("RecordToggleButton")!;
    private Button PinButtonEl => this.FindControl<Button>("PinButton")!;
    private Button NextDayEl => this.FindControl<Button>("NextDayButton")!;
    private Control MainViewEl => this.FindControl<Control>("MainView")!;
    private Control SettingsViewEl => this.FindControl<Control>("SettingsView")!;
    private Button FilterAppButtonEl => this.FindControl<Button>("FilterAppButton")!;
    private Button FilterOpButtonEl => this.FindControl<Button>("FilterOpButton")!;
    private Button FilterTimeButtonEl => this.FindControl<Button>("FilterTimeButton")!;
    private Button FilterClearButtonEl => this.FindControl<Button>("FilterClearButton")!;
    private Fold FilterListPanelEl => this.FindControl<Fold>("FilterListPanel")!;
    private WrapPanel FilterListItemsEl => this.FindControl<WrapPanel>("FilterListItems")!;
    private Fold FilterTimePanelEl => this.FindControl<Fold>("FilterTimePanel")!;
    private TextBox FilterFromTextEl => this.FindControl<TextBox>("FilterFromText")!;
    private TextBox FilterUntilTextEl => this.FindControl<TextBox>("FilterUntilText")!;
    private TextBlock FilterTimeHintEl => this.FindControl<TextBlock>("FilterTimeHint")!;
    private Fold UpdateBannerEl => this.FindControl<Fold>("UpdateBanner")!;
    private TextBlock UpdateBannerTextEl => this.FindControl<TextBlock>("UpdateBannerText")!;
    private Avalonia.Controls.Shapes.Ellipse RecordIconEl => this.FindControl<Avalonia.Controls.Shapes.Ellipse>("RecordIcon")!;
    private TextBlock RecordStateTextEl => this.FindControl<TextBlock>("RecordStateText")!;
    private TextBlock FilterAppTextEl => this.FindControl<TextBlock>("FilterAppText")!;
    private TextBlock FilterOpTextEl => this.FindControl<TextBlock>("FilterOpText")!;
    private TextBlock FilterTimeTextEl => this.FindControl<TextBlock>("FilterTimeText")!;
    private Chevron FilterAppChevronEl => this.FindControl<Chevron>("FilterAppChevron")!;
    private Chevron FilterOpChevronEl => this.FindControl<Chevron>("FilterOpChevron")!;
    private Chevron FilterTimeChevronEl => this.FindControl<Chevron>("FilterTimeChevron")!;
    private TextBlock PinIconEl => this.FindControl<TextBlock>("PinIcon")!;
    private TextBlock FilterEmptyLabelEl => this.FindControl<TextBlock>("FilterEmptyLabel")!;

    public MainWindow()
    {
        AvaloniaXamlLoader.Load(this);
        InitMotion();
        InitTimeline();

        this.FindControl<Button>("PrevDayButton")!.Click += (_, _) => { _shownDay = _shownDay.AddDays(-1); Reload(); };
        NextDayEl.Click += (_, _) => { _shownDay = _shownDay.AddDays(1); Reload(); };
        RecordToggleEl.Click += (_, _) => ToggleRecording();
        PinButtonEl.Click += (_, _) =>
        {
            _pinned = !_pinned;
            ToolTip.SetTip(PinButtonEl, _pinned ? "ピン留めを外す" : "ピン留め");
            // 固定中は Windows の強調色。赤は「記録中」だけに使う
            PinIconEl.Text = _pinned ? "\uE841" : "\uE718";
            PaintBand();
        };
        this.FindControl<Button>("SettingsButton")!.Click += (_, _) => ShowSettings();
        this.FindControl<Button>("SettingsBackButton")!.Click += (_, _) => CloseSettings();
        FilterAppButtonEl.Click += (_, _) => ToggleFilterList("app");
        FilterOpButtonEl.Click += (_, _) => ToggleFilterList("op");
        FilterTimeButtonEl.Click += (_, _) =>
        {
            var open = !FilterTimePanelEl.IsOpen;
            FilterListPanelEl.IsOpen = false;
            _filterListMode = "";
            FilterTimePanelEl.IsOpen = open;
            TurnFilterArrows();
        };
        this.FindControl<Button>("FilterTimeApplyButton")!.Click += (_, _) => ApplyTimeFilter();
        this.FindControl<Button>("FilterTimeClearButton")!.Click += (_, _) =>
        {
            _filterFromMinutes = null;
            _filterUntilMinutes = null;
            FilterFromTextEl.Text = "";
            FilterUntilTextEl.Text = "";
            FilterTimeHintEl.Text = "時間帯を入力してください（例：9:00 〜 12:00）";
            FilterTimeHintEl.Foreground = Palette.Secondary;
            ApplyFilter();
        };
        FilterClearButtonEl.Click += (_, _) =>
        {
            _filterApps.Clear();
            _filterOps.Clear();
            _filterFromMinutes = null;
            _filterUntilMinutes = null;
            FilterFromTextEl.Text = "";
            FilterUntilTextEl.Text = "";
            _filterListMode = "";
            FilterListPanelEl.IsOpen = false;
            FilterTimePanelEl.IsOpen = false;
            TurnFilterArrows();
            ApplyFilter();
        };
        this.FindControl<Button>("UpdateNowButton")!.Click += async (_, _) => await InstallUpdateAsync();
        this.FindControl<Button>("UpdateLaterButton")!.Click += (_, _) =>
        {
            // 「あとで」は、次に確認するまで知らせを隠す
            if (_availableUpdate != null) _updateDismissedTag = _availableUpdate.Tag;
            UpdateBannerEl.IsOpen = false;
        };
        // 枝を開いて中身が横に長くなったら、パネルを広げる
        HistoryTreeEl.RowsChanged += AdjustWidth;
        // 明るい・暗いが切り替わったら、コードで付けた色も付け直す
        ActualThemeVariantChanged += (_, _) =>
        {
            ShowRecordingState();
            UpdateFilterButtons();
            PaintBand();
            FilterClearButtonEl.Foreground = AccentBrush();
        };
        PaintBand();
        InitSettingsControls();
        InitReview();
        InstallUiHooks();
        FilterClearButtonEl.Foreground = AccentBrush();
        // パネルを押したら、入力を奪わない形は終わりにする（文字入力などのため）。
        // 形を戻しただけでは窓が前に来ず、Esc が届かないことがあったので、
        // 戻した後に窓を前に出す（Activate）まで行う。
        // 記録の行など、内側の部品が先に受け取って済みにしてしまう物でも
        // 届くよう、トンネル（先に届く方）＋済みの物も受け取る形で受ける
        AddHandler(PointerPressedEvent, (_, _) =>
        {
            if (!_noActivate) return;
            _noActivate = false;
            var handle = this.TryGetPlatformHandle()?.Handle ?? IntPtr.Zero;
            Native.SetNoActivate(handle, false);
            Activate();
        }, Avalonia.Interactivity.RoutingStrategies.Tunnel, true);
        // 日付が変わった時の掃除は、パネルを開かなくても効くよう、別に見る
        _cleanupTimer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(1) };
        _cleanupTimer.Tick += (_, _) => { CheckReviewNotice(); MaybeCleanupOldRecords(); };
        _cleanupTimer.Start();

        // 外を押したら閉じる（固定中は閉じない）。
        // トレイアイコンをもう一度押した時、Deactivated が Click より先に
        // 届いて「閉じて→開く」になるのを防ぐため、0.25秒待ってから閉じる
        // （StowBoardと同じ形）。その間に開き直されたら取り消す。
        Deactivated += (_, _) =>
        {
            if (_pinned || !_isOpen) return;
            // 端から出した時は入力を持っていないので、ここでは閉じない
            // （閉じるのは、マウスが離れた時と Esc とアイコン・キー）
            if (_openMode == OpenMode.Edge) return;
            _hideTimer?.Stop();
            _hideTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
            _hideTimer.Tick += (_, _) =>
            {
                _hideTimer?.Stop();
                if (!_pinned) HidePanel();
            };
            _hideTimer.Start();
        };
        Activated += (_, _) => _hideTimer?.Stop();
        // Esc では固定中でも閉じる
        KeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            // タイムラインの詳細を固定している時は、先にそれだけを閉じる
            if (!_settingsOpen && AppSettings.ShowTimeline && TimelineEl.Unpin()) return;
            HidePanel();
        };
        // トレイの「終了」以外ではウィンドウを閉じきらない
        WarmUpSettings();
        Closing += (_, e) =>
        {
            if (!_allowClose)
            {
                e.Cancel = true;
                HidePanel();
            }
        };
    }

    // ---------- 起動・記録の開始／停止 ----------
    /// <summary>起動時に1回。パネルを出さずに記録だけ始める。
    /// 実際に記録が始まったかどうかを返す（初回のお知らせの表示判定に使う）。</summary>
    public bool StartRecording()
    {
        if (_recorder != null) return _recorder.IsRecording;
        if (Clipboard == null) return false; // 取れない環境では、最初に開いた時に始める
        _recorder = new Recorder(Clipboard);
        _recorder.OnEvent += OnRecorded;
        CheckReviewNotice(); // 古い記録を消す前に、使い始めた日を決める
        _recorder.Start();
        Reload();
        RecordingStateChanged?.Invoke();
        MaybeAutoUpdateCheck();
        return _recorder.IsRecording;
    }

    public void ToggleRecording()
    {
        if (_recorder == null)
        {
            StartRecording();
            return;
        }
        if (_recorder.IsRecording)
        {
            _recorder.Stop();
        }
        else
        {
            _recorder.Start();
        }
        ShowRecordingState();
        RecordingStateChanged?.Invoke();
    }

    /// <summary>一番上の段の、テーマで変わる所（下の余白と、ピン留めの色）。</summary>
    private void PaintBand()
    {
        Classes.Set("contrast", App.IsContrast);
        this.FindControl<Control>("TopBand")!.Margin = new Thickness(10, 10, 10, App.IsContrast ? 10 : 2);
        if (_pinned) PinIconEl.Foreground = AccentBrush();
        else PinIconEl.ClearValue(TextBlock.ForegroundProperty);
    }

    private void ShowRecordingState()
    {
        var on = IsRecording;
        RecordStateTextEl.Text = on ? "記録中" : "停止中";
        RecordStateTextEl.Foreground = RecordIconEl.Fill = on ? Palette.Recording : Palette.Secondary;
    }

    // ---------- パネルの開閉 ----------
    public void TogglePanel()
    {
        if (_isOpen) HidePanel();
        else ShowPanel();
    }

    public void ShowPanel() => ShowPanel(OpenMode.Manual);

    private void ShowPanel(OpenMode mode)
    {
        _hideTimer?.Stop();
        _openMode = mode;
        _outsideSince = null;
        if (_recorder == null) StartRecording();
        _shownDay = DateTime.Today;
        CloseSettingsViewOnly();
        _page.Jump(0);
        ReviewMessageBarEl.IsOpen = false;
        Reload();
        AdjustWidth();
        // 引っ込む途中で出し直した時は、場所を変えずにそのまま戻す
        if (!IsVisible)
        {
            _fromTray = mode == OpenMode.Manual && AppSettings.Position == PanelPosition.Tray;
            _slide.Jump(0);
        }
        PlaceWindow(_frameWidth.Target);
        if (mode == OpenMode.Edge)
        {
            // 端から出した時は、使っているアプリから入力を奪わない。
            // 「押しても入力が移らない窓」にして出し、入力の向きも
            // 出す直前に前面だった窓へ戻す。Esc も自分の物にしない。
            // パネルを押したら、通常の窓に戻る（PointerPressed の処理）。
            var prev = Native.ForegroundHandle();
            Show();
            var handle = this.TryGetPlatformHandle()?.Handle ?? IntPtr.Zero;
            Native.SetNoActivate(handle, true);
            _noActivate = true;
            if (prev != IntPtr.Zero) Native.SetForeground(prev);
        }
        else
        {
            Show();
            Activate();
        }
        SlideIn();
    }

    /// <summary>トレイの「設定」から。パネルを設定の画面で開く。</summary>
    public void ShowSettings()
    {
        var wasOpen = _isOpen;
        if (!wasOpen) ShowPanel(OpenMode.Manual);
        _settingsOpen = true;
        ShowSide(SettingsViewEl);
        LoadSettingsControls();
        // 開くキーの競合の知らせは、登録が終わってから確かめる
        // （起動直後は、まだ登録の途中かもしれないため）
        HotkeyWarnTextEl.IsVisible = Hotkey.Conflict;
        if (!wasOpen)
        {
            _page.Jump(1);
            return;
        }
        _page.To(1, Spring.Standard);
    }

    private void CloseSettings()
    {
        _settingsOpen = false;
        CloseSettingsViewOnly();
        Reload();
    }

    private void CloseSettingsViewOnly()
    {
        _settingsOpen = false;
        _page.To(0, Spring.Standard);
    }

    /// <summary>トレイの「終了」から呼ぶ。本当に閉じる。</summary>
    public void Shutdown()
    {
        _allowClose = true;
        _recorder?.Dispose();
        Close();
    }

    // ---------- 記録が来た時 ----------
    private void OnRecorded(HistoryEvent ev)
    {
        Store.Append(ev);
        CountRecorded(ev);
        if (!_isOpen) return;
        // 別の日を見ていても、タイムラインなら日付の一覧の件数が変わる
        if (_shownDay.Date != DateTime.Today && AppSettings.Look == HistoryLook.Tree) return;
        if (_refreshQueued) return;
        _refreshQueued = true;
        _refreshTimer ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        _refreshTimer.Tick -= OnRefreshTick;
        _refreshTimer.Tick += OnRefreshTick;
        _refreshTimer.Start();
    }

    private void OnRefreshTick(object? sender, EventArgs e)
    {
        // 出てくる動きの途中では作り直さない（引っかかって見えるため）。次の回に回す
        if (_slide.Running) return;
        _refreshTimer?.Stop();
        _refreshQueued = false;
        _ = RefreshAsync();
    }

    /// <summary>記録が増えた時の読み直し。読むのは裏でやり、画面は止めない。</summary>
    private async Task RefreshAsync()
    {
        var (turn, day) = (++_loadTurn, _shownDay);
        var loaded = await Task.Run(() => Store.LoadDay(day));
        if (turn != _loadTurn || day != _shownDay) return;
        _dayEvents = loaded;
        ApplyFilter();
        MaybeCleanupOldRecords();
    }

    // ---------- ツリーの組み立てと絞り込み ----------
    private void Reload()
    {
        _loadTurn++; // 裏で読んでいる途中の物は使わない
        DateLabelEl.Text = $"{_shownDay:yyyy/MM/dd}";
        NextDayEl.IsEnabled = _shownDay.Date < DateTime.Today; // 未来の日付には進めない
        _dayEvents = Store.LoadDay(_shownDay);
        ApplyFilter();
        MaybeCleanupOldRecords();
    }

    private TreeBuildOptions CurrentBuildOptions() => new()
    {
        GroupMinutes = AppSettings.GroupMinutes,
        FilterApps = _filterApps,
        FilterKinds = _filterOps,
        FromMinutes = _filterFromMinutes,
        UntilMinutes = _filterUntilMinutes
    };

    private bool FilterIsActive => _filterApps.Count > 0 || _filterOps.Count > 0
        || _filterFromMinutes != null || _filterUntilMinutes != null;

    private void ApplyFilter()
    {
        if (_focus is { } focus && focus.Day != _shownDay.Date) _focus = null; // 日付を変えたら、その日の全部に戻る
        _displayRoots = TreeBuilder.Build(_dayEvents, _focus == null ? CurrentBuildOptions() : FocusOptions());
        var shown = (_shownDay.Date, _focus?.Start);
        var fresh = _listed != shown;
        _listed = shown;
        if (_focus == null) HistoryTreeEl.Show(_displayRoots, fresh);
        else HistoryTreeEl.ShowOpened(_displayRoots, fresh);
        ShowFocusBar();
        FilterEmptyLabelEl.IsVisible = _displayRoots.Count == 0;
        FilterEmptyLabelEl.Text = FilterIsActive ? "該当する記録はありません" : "この日の記録はありません";
        UpdateFilterButtons();
        ShowTimeline();
    }

    /// <summary>日時の絞り込みを適用する。時刻は「9:00」の形で読む。
    /// 片方だけでもよい。読めない時は知らせて、適用しない。</summary>
    private void ApplyTimeFilter()
    {
        int? from = null, until = null;
        var fromText = (FilterFromTextEl.Text ?? "").Trim();
        var untilText = (FilterUntilTextEl.Text ?? "").Trim();
        if (fromText.Length > 0)
        {
            if (!TryParseClock(fromText, out var f)) { ShowTimeFilterError(); return; }
            from = f;
        }
        if (untilText.Length > 0)
        {
            if (!TryParseClock(untilText, out var u)) { ShowTimeFilterError(); return; }
            until = u;
        }
        if (from is int ff && until is int uu && uu < ff) { ShowTimeFilterError(); return; }
        _filterFromMinutes = from;
        _filterUntilMinutes = until;
        _focus = null;
        FilterTimeHintEl.Text = "時間帯を入力してください（例：9:00 〜 12:00）";
        FilterTimeHintEl.Foreground = Palette.Secondary;
        ApplyFilter();
    }

    private void ShowTimeFilterError()
    {
        FilterTimeHintEl.Text = "時刻は「9:00」の形で入力してください。終了は、開始より後にしてください";
        FilterTimeHintEl.Foreground = Palette.Danger;
    }

    private static bool TryParseClock(string text, out int minutes)
    {
        minutes = 0;
        var parts = text.Split(':');
        if (parts.Length != 2) return false;
        if (!int.TryParse(parts[0], out var h) || !int.TryParse(parts[1], out var m)) return false;
        if (h < 0 || h > 23 || m < 0 || m > 59) return false;
        minutes = h * 60 + m;
        return true;
    }

    private static string ClockText(int minutes) => $"{minutes / 60}:{minutes % 60:00}";

    private void UpdateFilterButtons()
    {
        FilterAppTextEl.Text = _filterApps.Count == 0
            ? "アプリ：すべて"
            : $"アプリ：{string.Join("・", _filterApps.Take(2))}{(_filterApps.Count > 2 ? " ほか" : "")}";
        FilterOpTextEl.Text = _filterOps.Count == 0
            ? "操作：すべて"
            : $"操作：{string.Join("・", _filterOps.Select(OpLabel).Take(2))}{(_filterOps.Count > 2 ? " ほか" : "")}";
        FilterTimeTextEl.Text = _filterFromMinutes == null && _filterUntilMinutes == null
            ? "日時：すべて"
            : $"日時：{(_filterFromMinutes is int f ? ClockText(f) : "")}〜{(_filterUntilMinutes is int u ? ClockText(u) : "")}";
        Paint(FilterAppButtonEl, FilterAppChevronEl, _filterApps.Count > 0);
        Paint(FilterOpButtonEl, FilterOpChevronEl, _filterOps.Count > 0);
        Paint(FilterTimeButtonEl, FilterTimeChevronEl, _filterFromMinutes != null || _filterUntilMinutes != null);
        FilterClearButtonEl.IsVisible = FilterIsActive;
    }

    /// <summary>絞り込んでいる項目のボタンは、Windows の強調色にする。</summary>
    private static void Paint(Button button, Chevron arrow, bool active)
    {
        PaintChip(button, active);
        if (active) arrow.Brush = AccentBrush();
        else arrow.ClearValue(Chevron.BrushProperty);
    }

    private static void PaintChip(Button button, bool active)
    {
        if (!active)
        {
            button.ClearValue(BackgroundProperty);
            button.ClearValue(ForegroundProperty);
            button.ClearValue(BorderBrushProperty);
            return;
        }
        // ハイコントラストでは、面は黒いままで、枠と文字を黄色にする
        button.Background = App.IsContrast ? Palette.Get("ChipBrush") : AccentTintBrush();
        button.BorderBrush = button.Foreground = AccentBrush();
    }

    /// <summary>開いている選択リストのボタンの矢印を、上向きにする。</summary>
    private void TurnFilterArrows()
    {
        FilterAppChevronEl.IsOpen = FilterListPanelEl.IsOpen && _filterListMode == "app";
        FilterOpChevronEl.IsOpen = FilterListPanelEl.IsOpen && _filterListMode == "op";
        FilterTimeChevronEl.IsOpen = FilterTimePanelEl.IsOpen;
    }

    private static string OpLabel(EventKind kind) => kind switch
    {
        EventKind.Click => "クリック",
        EventKind.Copy => "コピー",
        EventKind.Cut => "切り取り",
        EventKind.Paste => "貼り付け",
        EventKind.DragDrop => "ドラッグ&ドロップ",
        EventKind.AppSwitch => "アクティブ",
        _ => kind.ToString()
    };

    private void ToggleFilterList(string mode)
    {
        if (_filterListMode == mode && FilterListPanelEl.IsOpen)
        {
            _filterListMode = "";
            FilterListPanelEl.IsOpen = false;
            TurnFilterArrows();
            return;
        }
        _filterListMode = mode;
        FilterTimePanelEl.IsOpen = false;
        FilterListItemsEl.Children.Clear();
        if (mode == "app")
        {
            // その日に記録のあるアプリ名を出す。選んでいるアプリは、その日に
            // 記録がなくても一覧に残す（残さないと外せなくなるため）
            var apps = _dayEvents.Select(e => e.AppName)
                .Where(a => a.Length > 0)
                .Distinct()
                .ToList();
            foreach (var selected in _filterApps)
            {
                if (!apps.Contains(selected)) apps.Add(selected);
            }
            if (apps.Count == 0)
            {
                FilterListItemsEl.Children.Add(new TextBlock { Text = "この日の記録はありません" });
            }
            foreach (var app in apps)
            {
                var cb = new CheckBox { Content = app, IsChecked = _filterApps.Contains(app) };
                cb.IsCheckedChanged += (_, _) =>
                {
                    if (cb.IsChecked == true) _filterApps.Add(app);
                    else _filterApps.Remove(app);
                    ApplyFilter();
                };
                FilterListItemsEl.Children.Add(cb);
            }
        }
        else
        {
            foreach (var kind in new[] { EventKind.Click, EventKind.Copy, EventKind.Cut, EventKind.Paste, EventKind.DragDrop, EventKind.AppSwitch })
            {
                var cb = new CheckBox { Content = OpLabel(kind), IsChecked = _filterOps.Contains(kind) };
                cb.IsCheckedChanged += (_, _) =>
                {
                    if (cb.IsChecked == true) _filterOps.Add(kind);
                    else _filterOps.Remove(kind);
                    ApplyFilter();
                };
                FilterListItemsEl.Children.Add(cb);
            }
        }
        FilterListPanelEl.IsOpen = true;
        TurnFilterArrows();
    }

    // ---------- 強調色 ----------
    internal static IBrush AccentBrush()
    {
        if (App.IsContrast) return new SolidColorBrush(App.Yellow);
        var argb = Native.TryGetAccentArgb();
        if (argb is uint u)
        {
            var c = Color.FromUInt32(u);
            return new SolidColorBrush(Color.FromArgb(255, c.R, c.G, c.B));
        }
        return new SolidColorBrush(Color.Parse("#0A64C8"));
    }

    internal static IBrush AccentTintBrush()
    {
        if (App.IsContrast) return new SolidColorBrush(App.Cyan);
        var argb = Native.TryGetAccentArgb();
        if (argb is uint u)
        {
            var c = Color.FromUInt32(u);
            return new SolidColorBrush(Color.FromArgb(56, c.R, c.G, c.B));
        }
        return new SolidColorBrush(Color.Parse("#2B0A64C8"));
    }

    // ---------- 古い記録の自動消去の確認 ----------
    private void MaybeCleanupOldRecords()
    {
        if (AppSettings.AutoDeleteDays <= 0) return;
        if (_lastCleanupDate == DateTime.Today) return;
        _lastCleanupDate = DateTime.Today;
        Store.CleanupOldRecords(AppSettings.AutoDeleteDays);
        ReloadDays();
    }

    // ---------- 端から出す・離れたらしまう・開くキー ----------
    private void InstallUiHooks()
    {
        _uiMouseProc = UiMouseHookCallback;
        var hMod = Native.GetModuleHandle(null);
        _uiMouseHook = Native.SetWindowsHookEx(Native.WH_MOUSE_LL, _uiMouseProc, hMod, 0);
        _edgeTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        _edgeTimer.Tick += (_, _) => EvaluateEdge();
        _edgeTimer.Start();
        // 開くキーは RegisterHotKey で受ける（ほかのアプリと重なったら設定で知らせる）
        Hotkey.Start(() => Dispatcher.UIThread.Post(() => TogglePanel()));
    }

    private IntPtr UiMouseHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && (int)wParam == 0x0200) // WM_MOUSEMOVE
        {
            try
            {
                var data = Marshal.PtrToStructure<Native.MsLlHookStruct>(lParam);
                _cursor = data.Pt;
            }
            catch { }
        }
        return Native.CallNextHookEx(_uiMouseHook, nCode, wParam, lParam);
    }

    private void EvaluateEdge()
    {
        // マウスのある画面で判定し、その画面に出す（画面が2枚の時）
        var screen = Screens.ScreenFromPoint(new PixelPoint(_cursor.X, _cursor.Y)) ?? Screens.Primary;
        if (_isOpen) _wasVisible = true;
        else if (_wasVisible)
        {
            // 閉じた直後は、マウスが端にある間は出し直さない
            // （Esc で閉めても、端に置いたままだとすぐ出てしまうため）
            _wasVisible = false;
            _edgeSuppressed = true;
        }
        if (!_isOpen)
        {
            // パネルの高さの範囲にいる時だけ出す（タスクバーの角などでは出さない）
            var atEdge = screen != null
                && _cursor.X >= screen.WorkingArea.Right - 2
                && _cursor.Y >= screen.WorkingArea.Y
                && _cursor.Y < screen.WorkingArea.Y + screen.WorkingArea.Height;
            if (!atEdge) _edgeSuppressed = false;
            if (!AppSettings.EdgeShow || !atEdge || _edgeSuppressed
                || Native.IsMouseButtonDown() || Native.IsForegroundFullscreen())
            {
                _edgeSince = null;
                return;
            }
            _edgeSince ??= DateTime.Now;
            if ((DateTime.Now - _edgeSince.Value).TotalMilliseconds >= AppSettings.EdgeDelayMs)
            {
                _edgeSince = null;
                _panelScreen = screen;
                ShowPanel(OpenMode.Edge);
            }
            return;
        }
        // 端から出した時だけ、マウスが離れたらしまう（固定中・設定中は除く）。
        // 画面の右端まではパネルの中として扱い、外に0.28秒続けて
        // いた時にしまう（端の行き来でちらつかせないため）。
        if (_openMode != OpenMode.Edge || _pinned || _settingsOpen || _grab != null) return;
        var panelScreen = _panelScreen ?? Screens.Primary;
        if (panelScreen == null) return;
        var area = panelScreen.WorkingArea;
        var right = area.Right;
        var left = right - (int)Math.Round((_frameWidth.Target + FrameMargin * 2) * panelScreen.Scaling) - 6;
        var top = area.Y - 6;
        var bottom = area.Bottom + 6;
        var inside = _cursor.X >= left && _cursor.X <= right
            && _cursor.Y >= top && _cursor.Y <= bottom;
        if (inside)
        {
            _outsideSince = null;
            return;
        }
        _outsideSince ??= DateTime.Now;
        if ((DateTime.Now - _outsideSince.Value).TotalMilliseconds >= 280)
        {
            _outsideSince = null;
            HidePanel();
        }
    }

    // ---------- 設定の画面 ----------
    private bool _loadingSettings;
    private int _pendingAutoDeleteDays = -1;

    private ToggleSwitch AutoStartSwitchEl => this.FindControl<ToggleSwitch>("AutoStartSwitch")!;
    private ToggleSwitch EdgeShowSwitchEl => this.FindControl<ToggleSwitch>("EdgeShowSwitch")!;
    private ComboBox ThemeComboEl => this.FindControl<ComboBox>("ThemeCombo")!;
    private ComboBox PositionComboEl => this.FindControl<ComboBox>("PositionCombo")!;
    private ComboBox EdgeDelayComboEl => this.FindControl<ComboBox>("EdgeDelayCombo")!;
    private ComboBox HotkeyComboEl => this.FindControl<ComboBox>("HotkeyCombo")!;
    private TextBlock HotkeyWarnTextEl => this.FindControl<TextBlock>("HotkeyWarnText")!;
    private ToggleSwitch RecordCopySwitchEl => this.FindControl<ToggleSwitch>("RecordCopySwitch")!;
    private ToggleSwitch RecordCutSwitchEl => this.FindControl<ToggleSwitch>("RecordCutSwitch")!;
    private ToggleSwitch RecordDragDropSwitchEl => this.FindControl<ToggleSwitch>("RecordDragDropSwitch")!;
    private ToggleSwitch RecordPasteSwitchEl => this.FindControl<ToggleSwitch>("RecordPasteSwitch")!;
    private ToggleSwitch RecordClickSwitchEl => this.FindControl<ToggleSwitch>("RecordClickSwitch")!;
    private ToggleSwitch RecordAllClicksSwitchEl => this.FindControl<ToggleSwitch>("RecordAllClicksSwitch")!;
    private Fold ExcludedPickerPanelEl => this.FindControl<Fold>("ExcludedPickerPanel")!;
    private WrapPanel ExcludedPickerItemsEl => this.FindControl<WrapPanel>("ExcludedPickerItems")!;
    private TextBlock ExcludedCurrentTextEl => this.FindControl<TextBlock>("ExcludedCurrentText")!;
    private ComboBox AutoDeleteComboEl => this.FindControl<ComboBox>("AutoDeleteCombo")!;
    private Fold AutoDeleteConfirmPanelEl => this.FindControl<Fold>("AutoDeleteConfirmPanel")!;
    private TextBlock AutoDeleteConfirmTextEl => this.FindControl<TextBlock>("AutoDeleteConfirmText")!;
    private ComboBox GroupComboEl => this.FindControl<ComboBox>("GroupCombo")!;
    private Fold ErasePanelEl => this.FindControl<Fold>("ErasePanel")!;
    private WrapPanel EraseAppItemsEl => this.FindControl<WrapPanel>("EraseAppItems")!;
    private WrapPanel EraseOpItemsEl => this.FindControl<WrapPanel>("EraseOpItems")!;
    private ComboBox ErasePeriodComboEl => this.FindControl<ComboBox>("ErasePeriodCombo")!;
    private Fold EraseCustomPanelEl => this.FindControl<Fold>("EraseCustomPanel")!;
    private DatePicker EraseStartDateEl => this.FindControl<DatePicker>("EraseStartDate")!;
    private DatePicker EraseEndDateEl => this.FindControl<DatePicker>("EraseEndDate")!;
    private TextBox EraseStartTimeEl => this.FindControl<TextBox>("EraseStartTime")!;
    private TextBox EraseEndTimeEl => this.FindControl<TextBox>("EraseEndTime")!;
    private TextBlock EraseCustomHintEl => this.FindControl<TextBlock>("EraseCustomHint")!;
    private TextBlock EraseCountTextEl => this.FindControl<TextBlock>("EraseCountText")!;
    private Fold EraseConfirmPanelEl => this.FindControl<Fold>("EraseConfirmPanel")!;
    private TextBlock EraseConfirmTextEl => this.FindControl<TextBlock>("EraseConfirmText")!;
    private TextBlock EraseResultTextEl => this.FindControl<TextBlock>("EraseResultText")!;
    private Button EraseGoButtonEl => this.FindControl<Button>("EraseGoButton")!;
    private TextBlock UpdateCurrentTextEl => this.FindControl<TextBlock>("UpdateCurrentText")!;
    private ToggleSwitch UpdateAutoSwitchEl => this.FindControl<ToggleSwitch>("UpdateAutoSwitch")!;
    private TextBlock UpdateStatusTextEl => this.FindControl<TextBlock>("UpdateStatusText")!;

    // まとめて削除の作業中の状態
    private readonly HashSet<string> _eraseApps = new();
    private readonly HashSet<EventKind> _eraseKinds = new();
    private List<HistoryEvent> _eraseAll = new();
    private DateTime _eraseNow = DateTime.Now;
    private DateTime _eraseCutoff = DateTime.MaxValue;
    private (DateTime? From, DateTime? Until) _eraseSpan;

    private void InitSettingsControls()
    {
        AutoStartSwitchEl.IsCheckedChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            App.SetAutoStartEnabled(AutoStartSwitchEl.IsChecked == true);
        };
        EdgeShowSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetEdgeShow(EdgeShowSwitchEl.IsChecked == true); };
        RecordCopySwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetRecordCopy(RecordCopySwitchEl.IsChecked == true); };
        RecordCutSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetRecordCut(RecordCutSwitchEl.IsChecked == true); };
        RecordDragDropSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetRecordDragDrop(RecordDragDropSwitchEl.IsChecked == true); };
        RecordPasteSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetRecordPaste(RecordPasteSwitchEl.IsChecked == true); };
        RecordClickSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetRecordClick(RecordClickSwitchEl.IsChecked == true); };
        RecordAllClicksSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetRecordAllClicks(RecordAllClicksSwitchEl.IsChecked == true); };
        ThemeComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            AppSettings.SetTheme((AppTheme)Math.Max(0, ThemeComboEl.SelectedIndex));
            (Application.Current as App)?.ApplyTheme();
        };
        PositionComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            AppSettings.SetPosition(PositionComboEl.SelectedIndex == 1 ? PanelPosition.Tray : PanelPosition.Edge);
            MoveToPosition();
        };
        EdgeDelayComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            var ms = EdgeDelayComboEl.SelectedIndex switch { 0 => 300, 1 => 500, 2 => 1000, 3 => 2000, _ => 500 };
            AppSettings.SetEdgeDelayMs(ms);
        };
        HotkeyComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            // 0〜3 はキーの文字（H / F / D / Q）、4 は「なし」
            if (HotkeyComboEl.SelectedIndex is >= 0 and <= 3)
            {
                AppSettings.SetUseHotkey(true);
                AppSettings.SetHotkeyLetter("HFDQ"[HotkeyComboEl.SelectedIndex].ToString());
            }
            else
            {
                AppSettings.SetUseHotkey(false);
            }
            // 競合の知らせは、登録が済んでから少し待って確かめる
            // （変えた直後は、まだ前の結果のままのことがあるため）
            var warnTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
            warnTimer.Tick += (_, _) =>
            {
                warnTimer.Stop();
                HotkeyWarnTextEl.IsVisible = Hotkey.Conflict;
            };
            warnTimer.Start();
        };
        GroupComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            var minutes = GroupComboEl.SelectedIndex switch { 0 => 1, 1 => 5, 2 => 10, 3 => 30, _ => 10 };
            AppSettings.SetGroupMinutes(minutes);
        };
        this.FindControl<Button>("ExcludedPickButton")!.Click += (_, _) =>
        {
            if (ExcludedPickerPanelEl.IsOpen)
            {
                ExcludedPickerPanelEl.IsOpen = false;
                return;
            }
            BuildExcludedPicker();
            ExcludedPickerPanelEl.IsOpen = true;
        };
        AutoDeleteComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            var days = AutoDeleteComboEl.SelectedIndex switch { 0 => 0, 1 => 30, 2 => 90, 3 => 365, _ => 0 };
            if (days == AppSettings.AutoDeleteDays)
            {
                AutoDeleteConfirmPanelEl.IsOpen = false;
                return;
            }
            // 確かめるのは、消す範囲が広がる時だけ。日数を長くする時と
            // 「消さない」に戻す時は、その場で決まる。
            var widens = days > 0 && (AppSettings.AutoDeleteDays == 0 || days < AppSettings.AutoDeleteDays);
            if (!widens)
            {
                AppSettings.SetAutoDeleteDays(days);
                AutoDeleteConfirmPanelEl.IsOpen = false;
                return;
            }
            _pendingAutoDeleteDays = days;
            AutoDeleteConfirmTextEl.Text = days >= 365
                ? "1年より前の記録を削除します。この操作は元に戻せません。"
                : $"{days}日より前の記録を削除します。この操作は元に戻せません。";
            AutoDeleteConfirmPanelEl.IsOpen = true;
        };
        this.FindControl<Button>("AutoDeleteConfirmButton")!.Click += (_, _) =>
        {
            if (_pendingAutoDeleteDays > 0)
            {
                AppSettings.SetAutoDeleteDays(_pendingAutoDeleteDays);
                // 「消す」を押したら、その場で消す
                Store.CleanupOldRecords(_pendingAutoDeleteDays);
                ReloadDays();
                _lastCleanupDate = DateTime.Today;
            }
            _pendingAutoDeleteDays = -1;
            AutoDeleteConfirmPanelEl.IsOpen = false;
        };
        this.FindControl<Button>("AutoDeleteCancelButton")!.Click += (_, _) =>
        {
            _pendingAutoDeleteDays = -1;
            AutoDeleteConfirmPanelEl.IsOpen = false;
            _loadingSettings = true;
            AutoDeleteComboEl.SelectedIndex = AppSettings.AutoDeleteDays switch { 0 => 0, 30 => 1, 90 => 2, 365 => 3, _ => 0 };
            _loadingSettings = false;
        };
        this.FindControl<Button>("OpenFolderButton")!.Click += (_, _) =>
        {
            try { Process.Start(new ProcessStartInfo("explorer.exe", Store.RootDir) { UseShellExecute = true }); } catch { }
        };
        InitEraseControls();
        UpdateAutoSwitchEl.IsCheckedChanged += (_, _) =>
        { if (!_loadingSettings) AppSettings.SetAutoUpdateCheck(UpdateAutoSwitchEl.IsChecked == true); };
        this.FindControl<Button>("UpdateCheckButton")!.Click += async (_, _) =>
            await RunUpdateCheckAsync(manual: true);
    }

    // ---------- アップデート ----------
    /// <summary>起動時の自動確認。1日1回だけ。失敗したら黙って
    /// 1時間後にやり直す（知らせるのは手動の確認の時だけ）。</summary>
    private void MaybeAutoUpdateCheck()
    {
        if (!AppSettings.AutoUpdateCheck) return;
        if (DateTime.UtcNow - AppSettings.LastUpdateCheckUtc < TimeSpan.FromDays(1)) return;
        _ = RunUpdateCheckAsync(manual: false);
    }

    private async Task RunUpdateCheckAsync(bool manual)
    {
        if (_updateCheckRunning) return;
        _updateCheckRunning = true;
        if (manual) UpdateStatusTextEl.Text = "アップデートを確認中…";
        try
        {
            var info = await Updater.CheckAsync();
            AppSettings.SetLastUpdateCheckUtc(DateTime.UtcNow);
            _updateRetryTimer?.Stop();
            if (info != null)
            {
                _availableUpdate = info;
                UpdateStatusTextEl.Text = $"アップデートが入手可能：{info.Version.Major}.{info.Version.Minor}.{info.Version.Build}";
                if (_updateDismissedTag != info.Tag)
                {
                    UpdateBannerTextEl.Text = $"アップデートが入手可能：{info.Version.Major}.{info.Version.Minor}.{info.Version.Build}";
                    UpdateBannerEl.IsOpen = true;
                }
            }
            else
            {
                _availableUpdate = null;
                UpdateBannerEl.IsOpen = false;
                if (manual) UpdateStatusTextEl.Text = "最新です";
                else UpdateStatusTextEl.Text = "";
            }
        }
        catch
        {
            if (manual)
            {
                UpdateStatusTextEl.Text = "アップデートを確認できませんでした。あとでやり直してください";
            }
            else
            {
                _updateRetryTimer?.Stop();
                _updateRetryTimer = new DispatcherTimer { Interval = TimeSpan.FromHours(1) };
                _updateRetryTimer.Tick += (_, _) =>
                {
                    _updateRetryTimer?.Stop();
                    _ = RunUpdateCheckAsync(manual: false);
                };
                _updateRetryTimer.Start();
            }
        }
        finally { _updateCheckRunning = false; }
    }

    private async Task InstallUpdateAsync()
    {
        if (_availableUpdate == null) return;
        var info = _availableUpdate;
        UpdateBannerTextEl.Text = "アップデート中…（完了後に自動で再起動します）";
        var ok = await Updater.DownloadVerifyAndLaunchAsync(info);
        if (ok)
        {
            Shutdown();
            if (Avalonia.Application.Current?.ApplicationLifetime
                is Avalonia.Controls.ApplicationLifetimes.IClassicDesktopStyleApplicationLifetime desktop)
            {
                desktop.Shutdown();
            }
        }
        else
        {
            UpdateBannerTextEl.Text = "アップデートできませんでした。あとでやり直してください";
        }
    }

    // ---------- 履歴の一括削除 ----------
    private void InitEraseControls()
    {
        this.FindControl<Button>("EraseOpenButton")!.Click += async (_, _) =>
        {
            if (ErasePanelEl.IsOpen)
            {
                ErasePanelEl.IsOpen = false;
                return;
            }
            _eraseApps.Clear();
            _eraseKinds.Clear();
            _eraseNow = DateTime.Now;
            _eraseCutoff = DateTime.MaxValue;
            EraseConfirmPanelEl.IsOpen = false;
            EraseResultTextEl.IsVisible = false;
            ErasePanelEl.IsOpen = true;
            EraseCountTextEl.Text = "集計中…";
            _loadingSettings = true;
            ErasePeriodComboEl.SelectedIndex = 0;
            EraseCustomPanelEl.IsOpen = false;
            EraseStartDateEl.SelectedDate = new DateTimeOffset(DateTime.Today);
            EraseEndDateEl.SelectedDate = new DateTimeOffset(DateTime.Today);
            EraseStartTimeEl.Text = "0:00";
            EraseEndTimeEl.Text = "23:59";
            _loadingSettings = false;
            _eraseAll = await Task.Run(() => Store.LoadAll());
            BuildErasePickers();
            UpdateEraseCount();
        };
        ErasePeriodComboEl.SelectionChanged += (_, _) =>
        {
            if (_loadingSettings) return;
            _eraseNow = DateTime.Now;
            EraseCustomPanelEl.IsOpen = ErasePeriodComboEl.SelectedIndex == 3;
            UpdateEraseCount();
        };
        EraseStartDateEl.SelectedDateChanged += (_, _) => UpdateEraseCount();
        EraseEndDateEl.SelectedDateChanged += (_, _) => UpdateEraseCount();
        EraseStartTimeEl.TextChanged += (_, _) => UpdateEraseCount();
        EraseEndTimeEl.TextChanged += (_, _) => UpdateEraseCount();
        this.FindControl<Button>("EraseCancelButton")!.Click += (_, _) =>
        {
            ErasePanelEl.IsOpen = false;
            EraseConfirmPanelEl.IsOpen = false;
        };
        EraseGoButtonEl.Click += (_, _) =>
        {
            // 押した時点で数え直してから、確認を出す。
            // この時刻より後に増えた記録は消さない
            _eraseNow = DateTime.Now;
            _eraseCutoff = DateTime.Now;
            var count = EraseCount(_eraseCutoff);
            if (count == 0) return;
            EraseConfirmTextEl.Text =
                $"{EraseSpanText()}の、{EraseTargetText()}の記録 {count} 件を削除します。この操作は元に戻せません。";
            EraseConfirmPanelEl.IsOpen = true;
        };
        this.FindControl<Button>("EraseBackButton")!.Click += (_, _) =>
        {
            EraseConfirmPanelEl.IsOpen = false;
        };
        this.FindControl<Button>("EraseExecuteButton")!.Click += async (_, _) =>
        {
            EraseConfirmPanelEl.IsOpen = false;
            EraseCountTextEl.Text = "削除中…";
            var (from, until) = _eraseSpan;
            var apps = new HashSet<string>(_eraseApps);
            var kinds = new HashSet<EventKind>(_eraseKinds);
            var cutoff = _eraseCutoff;
            var erased = await Task.Run(() => Store.Erase(apps, kinds, from, until, cutoff));
            EraseResultTextEl.Text = $"{erased} 件を削除しました";
            EraseResultTextEl.IsVisible = true;
            _eraseAll = await Task.Run(() => Store.LoadAll());
            BuildErasePickers();
            UpdateEraseCount();
            ReloadDays();
            Reload();
        };
    }

    private void BuildErasePickers()
    {
        EraseAppItemsEl.Children.Clear();
        var apps = _eraseAll.Select(e => e.AppName)
            .Where(a => a.Length > 0).Distinct()
            .OrderBy(a => a, StringComparer.OrdinalIgnoreCase).ToList();
        foreach (var selected in _eraseApps)
        {
            if (!apps.Contains(selected)) apps.Add(selected);
        }
        if (apps.Count == 0)
            EraseAppItemsEl.Children.Add(new TextBlock { Text = "記録がありません" });
        foreach (var app in apps)
        {
            var cb = new CheckBox
            {
                Content = app,
                IsChecked = _eraseApps.Contains(app),
                Margin = new Thickness(0, 0, 14, 4)
            };
            cb.IsCheckedChanged += (_, _) =>
            {
                if (cb.IsChecked == true) _eraseApps.Add(app);
                else _eraseApps.Remove(app);
                UpdateEraseCount();
            };
            EraseAppItemsEl.Children.Add(cb);
        }
        EraseOpItemsEl.Children.Clear();
        foreach (var kind in new[] { EventKind.Click, EventKind.Copy, EventKind.Cut, EventKind.Paste, EventKind.DragDrop, EventKind.AppSwitch })
        {
            var cb = new CheckBox
            {
                Content = OpLabel(kind),
                IsChecked = _eraseKinds.Contains(kind),
                Margin = new Thickness(0, 0, 14, 4)
            };
            cb.IsCheckedChanged += (_, _) =>
            {
                if (cb.IsChecked == true) _eraseKinds.Add(kind);
                else _eraseKinds.Remove(kind);
                UpdateEraseCount();
            };
            EraseOpItemsEl.Children.Add(cb);
        }
    }

    /// <summary>選んでいる期間（from から until の手前まで）。</summary>
    private (DateTime? From, DateTime? Until) ComputeEraseSpan()
    {
        switch (ErasePeriodComboEl.SelectedIndex)
        {
            case 1: return (_eraseNow.AddHours(-1), null);
            case 2: return (_eraseNow.Date, null);
            case 3:
                var sd = EraseStartDateEl.SelectedDate?.DateTime.Date ?? DateTime.Today;
                var ed = EraseEndDateEl.SelectedDate?.DateTime.Date ?? DateTime.Today;
                var fromOk = TryParseClock((EraseStartTimeEl.Text ?? "").Trim(), out var fm);
                var untilOk = TryParseClock((EraseEndTimeEl.Text ?? "").Trim(), out var um);
                var from = sd.AddMinutes(fromOk ? fm : 0);
                // 画面に出るのは分までなので、終わりの1分は丸ごと入れる
                var until = ed.AddMinutes((untilOk ? um : 23 * 60 + 59) + 1);
                return (from, until);
            default: return (null, null);
        }
    }

    private bool EraseCustomReversed =>
        ErasePeriodComboEl.SelectedIndex == 3
        && ComputeEraseSpan() is var (f, u) && f != null && u != null && u.Value <= f.Value;

    private int EraseCount(DateTime cutoff)
    {
        _eraseSpan = ComputeEraseSpan();
        return _eraseAll.Count(ev => Store.EraseFilterAccepts(
            ev, _eraseApps, _eraseKinds, _eraseSpan.From, _eraseSpan.Until, cutoff));
    }

    private void UpdateEraseCount()
    {
        if (!ErasePanelEl.IsOpen) return;
        var reversed = EraseCustomReversed;
        EraseCustomHintEl.IsVisible = reversed;
        var count = reversed ? 0 : EraseCount(DateTime.MaxValue);
        EraseCountTextEl.Text = $"{count} 件";
        EraseGoButtonEl.IsEnabled = count > 0;
    }

    private string EraseSpanText()
    {
        switch (ErasePeriodComboEl.SelectedIndex)
        {
            case 1: return "過去1時間";
            case 2: return "今日";
            case 3:
                var (f, u) = _eraseSpan;
                return f is DateTime ff && u is DateTime uu
                    ? $"{ff:yyyy/MM/dd HH:mm} 〜 {uu.AddMinutes(-1):yyyy/MM/dd HH:mm}"
                    : "日時を指定";
            default: return "全期間";
        }
    }

    private string EraseTargetText()
    {
        var apps = _eraseApps.Count == 0
            ? "すべてのアプリ"
            : string.Join("", _eraseApps.OrderBy(a => a, StringComparer.OrdinalIgnoreCase).Select(a => $"「{a}」"));
        var kinds = _eraseKinds.Count == 0
            ? "すべての操作"
            : string.Join("・", new[] { EventKind.Click, EventKind.Copy, EventKind.Cut, EventKind.Paste, EventKind.DragDrop, EventKind.AppSwitch }
                .Where(_eraseKinds.Contains).Select(OpLabel));
        return $"{apps}の{kinds}";
    }

    private void LoadSettingsControls()
    {
        _loadingSettings = true;
        AutoStartSwitchEl.IsChecked = App.IsAutoStartEnabled();
        EdgeShowSwitchEl.IsChecked = AppSettings.EdgeShow;
        ThemeComboEl.SelectedIndex = (int)AppSettings.Theme;
        PositionComboEl.SelectedIndex = AppSettings.Position == PanelPosition.Tray ? 1 : 0;
        EdgeDelayComboEl.SelectedIndex = AppSettings.EdgeDelayMs switch { 300 => 0, 500 => 1, 1000 => 2, 2000 => 3, _ => 1 };
        HotkeyComboEl.SelectedIndex = AppSettings.UseHotkey
            ? AppSettings.HotkeyLetter switch { "F" => 1, "D" => 2, "Q" => 3, _ => 0 }
            : 4;
        HotkeyWarnTextEl.IsVisible = Hotkey.Conflict;
        RecordCopySwitchEl.IsChecked = AppSettings.RecordCopy;
        RecordCutSwitchEl.IsChecked = AppSettings.RecordCut;
        RecordDragDropSwitchEl.IsChecked = AppSettings.RecordDragDrop;
        RecordPasteSwitchEl.IsChecked = AppSettings.RecordPaste;
        RecordClickSwitchEl.IsChecked = AppSettings.RecordClick;
        RecordAllClicksSwitchEl.IsChecked = AppSettings.RecordAllClicks;
        GroupComboEl.SelectedIndex = AppSettings.GroupMinutes switch { 1 => 0, 5 => 1, 10 => 2, 30 => 3, _ => 2 };
        AutoDeleteComboEl.SelectedIndex = AppSettings.AutoDeleteDays switch { 0 => 0, 30 => 1, 90 => 2, 365 => 3, _ => 0 };
        AutoDeleteConfirmPanelEl.IsOpen = false;
        ExcludedPickerPanelEl.IsOpen = false;
        ErasePanelEl.IsOpen = false;
        EraseConfirmPanelEl.IsOpen = false;
        UpdateCurrentTextEl.Text = Updater.CurrentVersionText;
        UpdateAutoSwitchEl.IsChecked = AppSettings.AutoUpdateCheck;
        UpdateStatusTextEl.Text = _availableUpdate != null
            ? $"アップデートが入手可能：{_availableUpdate.Version.Major}.{_availableUpdate.Version.Minor}.{_availableUpdate.Version.Build}"
            : "";
        _pendingAutoDeleteDays = -1;
        _loadingSettings = false;
        UpdateExcludedCurrentText();
    }

    /// <summary>記録しないアプリの候補：動いているアプリ＋その日の記録にある
    /// アプリ＋今選んでいる物、から選ぶ（名前を打ち込む形にはしない）。</summary>
    private void BuildExcludedPicker()
    {
        var candidates = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            foreach (var proc in Process.GetProcesses())
            {
                try
                {
                    if (proc.MainWindowHandle != IntPtr.Zero && proc.ProcessName.Length > 0)
                        candidates.Add(proc.ProcessName);
                }
                catch { }
            }
        }
        catch { }
        foreach (var app in Store.LoadDay(DateTime.Today).Select(e => e.AppName))
        {
            if (app.Length > 0) candidates.Add(app);
        }
        foreach (var app in AppSettings.ExcludedApps) candidates.Add(app);
        candidates.Remove("HistoryRecorder");

        ExcludedPickerItemsEl.Children.Clear();
        foreach (var name in candidates)
        {
            var cb = new CheckBox
            {
                Content = name,
                IsChecked = AppSettings.ExcludedApps.Any(a =>
                    string.Equals(a, name, StringComparison.OrdinalIgnoreCase)),
                Margin = new Thickness(0, 0, 14, 4)
            };
            cb.IsCheckedChanged += (_, _) =>
            {
                var list = new List<string>(AppSettings.ExcludedApps);
                if (cb.IsChecked == true) list.Add(name);
                else list.RemoveAll(a => string.Equals(a, name, StringComparison.OrdinalIgnoreCase));
                AppSettings.SetExcludedApps(list);
                UpdateExcludedCurrentText();
            };
            ExcludedPickerItemsEl.Children.Add(cb);
        }
        if (candidates.Count == 0)
            ExcludedPickerItemsEl.Children.Add(new TextBlock { Text = "候補がありません" });
    }

    private void UpdateExcludedCurrentText()
    {
        // すぐ上の行に「除外するアプリ」とあるので、名前だけを出す（無ければ何も出さない）
        ExcludedCurrentTextEl.Text = string.Join("、", AppSettings.ExcludedApps);
    }
}
