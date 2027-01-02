using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Avalonia.Platform;

namespace HistoryRecorder;

/// <summary>
/// パネルの動き（出し入れ・幅・設定との切り替え）。
/// 窓そのものを少しずつ動かすとカクつくので、窓はいちばん広い大きさで置いておき、
/// 中の見えている部分（Frame）だけを、画面の書き換えに合わせて動かす。
/// </summary>
public partial class MainWindow
{
    /// <summary>Frame のまわりの、影のための透明な余白（MainWindow.axaml の Margin と同じ）</summary>
    private const double FrameMargin = 12;
    private const double MinFrameWidth = 480;

    private readonly TranslateTransform _slideBy = new(), _mainBy = new(), _sideBy = new();
    /// <summary>記録の代わりに出す画面（設定かレビュー）</summary>
    private Control _side = null!;
    private Motion _slide = null!, _frameWidth = null!, _page = null!, _look = null!;
    private readonly TranslateTransform _thumbBy = new();
    /// <summary>タスクトレイの近くに出しているか（画面の端から出している時は false）</summary>
    private bool _fromTray;
    /// <summary>タスクトレイの近くに出す時の高さ（Mac版のメニューバーから出す時と同じ）</summary>
    private const double TrayHeight = 720;
    /// <summary>出しているかどうか。引っ込む動きの途中は、もう false</summary>
    private bool _isOpen;

    private Border FrameEl => this.FindControl<Border>("Frame")!;

    private void InitMotion()
    {
        FrameEl.RenderTransform = _slideBy;
        MainViewEl.RenderTransform = _mainBy;
        SettingsViewEl.RenderTransform = ReviewViewEl.RenderTransform = _sideBy;
        _side = SettingsViewEl;
        _frameWidth = new Motion(FrameEl, MinFrameWidth, w => FrameEl.Width = w);
        _slide = new Motion(this, 0, v =>
        {
            // タスクバーのある側（下か上）から出てくる
            _slideBy.X = _fromTray ? 0 : (1 - v) * (_frameWidth.Target + FrameMargin * 3);
            _slideBy.Y = _fromTray ? (1 - v) * Height * (_panelScreen is { } s && TaskbarOnTop(s) ? -1 : 1) : 0;
        });
        _page = new Motion(this, 0, p =>
        {
            var at = Math.Clamp(p, 0, 1);
            _mainBy.X = -30 * at;
            _sideBy.X = 30 * (1 - at);
            // 2つの画面の文字が重なって見えないよう、前の画面を先に消す
            // （0.01 は、見えないまま先に描いておくため。0 だと描くのが後回しになる）
            MainViewEl.Opacity = Math.Clamp(1 - at / 0.5, 0.01, 1);
            _side.Opacity = Math.Clamp((at - 0.35) / 0.65, 0.01, 1);
            MainViewEl.IsVisible = at < 1 || _page.Target == 0;
            _side.IsVisible = at > 0 || _page.Target == 1;
            MainViewEl.IsHitTestVisible = _page.Target == 0;
            _side.IsHitTestVisible = _page.Target == 1;
        });
        // ツリー（0）・タイムライン（1）・カード（2）・カレンダー（3）の切り替え
        LookThumbEl.RenderTransform = _thumbBy;
        _look = new Motion(this, 0, p =>
        {
            _thumbBy.X = p * LookThumbEl.Width;
            var pages = new Control[] { TreeLookEl, TimelineEl, CardsEl, CalendarEl };
            var next = (int)Math.Round(_look.Target);
            // 切り替わった割合。間に画面があっても同じ速さで入れ替え、間の画面は出さない
            var done = next == _lookFrom ? 1 : Math.Clamp((p - _lookFrom) / (next - _lookFrom), 0, 1);
            for (var i = 0; i < pages.Length; i++)
            {
                var isNext = i == next;
                pages[i].Opacity = isNext ? Math.Clamp((done - 0.35) / 0.65, 0, 1) : i == _lookFrom ? Math.Clamp(1 - done / 0.5, 0, 1) : 0;
                pages[i].IsVisible = isNext || pages[i].Opacity > 0;
                pages[i].IsHitTestVisible = isNext;
            }
        });
        InitWidthHandle();
        // 出している間に、画面の大きさや数が変わった時は、今ある画面の端へ合わせ直す
        Screens.Changed += (_, _) =>
        {
            if (_panelScreen is { } was) _panelScreen = Screens.All.FirstOrDefault(s => s.Bounds == was.Bounds);
            if (!_isOpen) return;
            _frameWidth.Jump(FittedWidth());
            PlaceWindow(_frameWidth.Target);
        };
    }

    /// <summary>この後に出す画面を選ぶ。もう片方が出ていたら、その場で入れ替える。</summary>
    private void ShowSide(Control view)
    {
        if (_side == view) return;
        _side.IsVisible = _side.IsHitTestVisible = false;
        _side = view;
        if (!_page.Running && _page.Target == 1) _page.Jump(1);
    }

    /// <summary>設定の部品は初めて並べる時に時間がかかるので、起動した時に見えないまま済ませておく
    /// （最初に設定を開いた時、動きが飛ばないように）。</summary>
    private void WarmUpSettings()
    {
        foreach (var view in new[] { SettingsViewEl, ReviewViewEl })
        {
            view.IsVisible = true;
            view.Measure(new Size(MinFrameWidth, 800));
            view.IsVisible = false;
        }
    }

    /// <summary>パネルを画面の右端へ滑り込ませる。Show() の後に呼ぶ。</summary>
    private void SlideIn()
    {
        _isOpen = true;
        PlaceWindow(_frameWidth.Target); // 倍率の違う画面へ移った時は、出した後にもう一度合わせる
        _slide.To(1, Spring.SlideIn);
    }

    /// <summary>パネルを右端へ引っ込める。途中でまた出した時は、そのまま戻る。</summary>
    private void HidePanel()
    {
        _hideTimer?.Stop();
        if (!_isOpen) return;
        _isOpen = false;
        _slide.To(0, Spring.SlideOut, () => { if (!_isOpen) Hide(); });
    }

    /// <summary>設定で出す場所を変えた時は、一度引っ込めて、新しい場所から設定の画面のまま出し直す。</summary>
    private void MoveToPosition()
    {
        if (!_isOpen || _fromTray == (AppSettings.Position == PanelPosition.Tray)) return;
        _hideTimer?.Stop();
        _isOpen = false;
        _slide.To(0, Spring.SlideOut, () =>
        {
            if (_isOpen) return;
            Hide();
            ShowSettings();
        });
    }

    private static bool TaskbarOnTop(Screen screen) => screen.WorkingArea.Y > screen.Bounds.Y;

    /// <summary>中身を途中で切らずに見せられる幅（広がりすぎない範囲で）</summary>
    private double FittedWidth()
    {
        var most = (_panelScreen ?? Screens.Primary) is { } screen ? MostWidth(screen) : MinFrameWidth;
        if (AppSettings.PanelWidth > 0) return Math.Clamp(AppSettings.PanelWidth, MinFrameWidth, most); // 自分で決めた幅
        return Math.Clamp(AppSettings.Look != HistoryLook.Tree ? 0 : Math.Ceiling(HistoryTreeEl.NeededWidth), MinFrameWidth, most);
    }

    /// <summary>枝を開いて中身が横に長くなったら、その分だけ広げる。縮めるのは次に出す時だけ
    /// （見ている間に縮むと、マウスが外に出て引っ込んでしまうため）。</summary>
    private void AdjustWidth()
    {
        var needed = FittedWidth();
        if (!_isOpen)
        {
            if (!IsVisible) _frameWidth.Jump(needed);
            return;
        }
        if (_grab != null || needed <= _frameWidth.Target + 0.5) return;
        PlaceWindow(needed); // 押せる範囲を先に広げておき、見えている部分だけを滑らかに動かす
        _frameWidth.To(needed, Spring.Standard);
    }

    /// <summary>縁をつかんでいる間の、マウスと縁のずれ</summary>
    private double? _grab;

    /// <summary>パネルの左の縁。ドラッグで幅を変え、ダブルクリックで自動の幅に戻す（Mac版と共通）。</summary>
    private void InitWidthHandle()
    {
        var handle = this.FindControl<WidthHandle>("WidthEdge")!;
        // Frame は右端に固定してあるので、右端からの距離がそのまま幅になる
        double Wide(PointerEventArgs e) => Bounds.Width - FrameMargin - e.GetPosition(this).X;
        handle.PointerPressed += (_, e) =>
        {
            if (!e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) return;
            if (e.ClickCount == 2)
            {
                _grab = null;
                SetPanelWidth(0);
                return;
            }
            _grab = Wide(e) - _frameWidth.Target;
            e.Pointer.Capture(handle);
            PlaceWindow(MostWidth(_panelScreen ?? Screens.Primary!)); // 動かしている間は、窓の全部を使う
        };
        handle.PointerMoved += (_, e) =>
        {
            if (_grab is not { } grab) return;
            _frameWidth.Jump(Math.Clamp(Wide(e) - grab, MinFrameWidth, MostWidth(_panelScreen ?? Screens.Primary!)));
            _dragged = true;
        };
        void End()
        {
            if (_grab == null) return;
            _grab = null;
            if (_dragged) AppSettings.SetPanelWidth(_frameWidth.Target);
            _dragged = false;
            PlaceWindow(_frameWidth.Target);
        }
        handle.PointerReleased += (_, _) => End();
        handle.PointerCaptureLost += (_, _) => End();
        handle.Stepped += step => SetPanelWidth(Math.Clamp(_frameWidth.Target + step, MinFrameWidth, MostWidth(_panelScreen ?? Screens.Primary!)));
    }

    private bool _dragged;
    /// <summary>切り替える前に出していた見せ方</summary>
    private int _lookFrom;

    /// <summary>0 は、中身に合わせて自動で変える最初の形に戻す時</summary>
    private void SetPanelWidth(double width)
    {
        AppSettings.SetPanelWidth(width);
        var next = FittedWidth();
        PlaceWindow(Math.Max(next, _frameWidth.Target));
        _frameWidth.To(next, Spring.Standard, () => { if (_grab == null) PlaceWindow(_frameWidth.Target); });
    }

    /// <summary>
    /// 窓を画面の右端に置く。窓は、いちばん広がった時の大きさのまま動かさない
    /// （途中で場所や大きさを変えると、中身が一瞬ずれて見えるため）。
    /// 代わりに、窓として働く範囲を Frame のある所だけにして、左の透明な所は下のアプリを押せるようにする。
    /// </summary>
    private void PlaceWindow(double frameWidth)
    {
        if ((_panelScreen ?? Screens.Primary) is not { } screen) return;
        _panelScreen = screen;
        var area = screen.WorkingArea;
        int Pixels(double frame) => Math.Min((int)Math.Ceiling((frame + FrameMargin * 2) * screen.Scaling), area.Width);
        var width = Pixels(MostWidth(screen));
        Width = width / screen.Scaling;
        var height = _fromTray ? Math.Min((int)Math.Ceiling(TrayHeight * screen.Scaling), area.Height) : area.Height;
        var top = _fromTray && !TaskbarOnTop(screen) ? area.Bottom - height : area.Y;
        Height = height / screen.Scaling;
        var handle = TryGetPlatformHandle()?.Handle ?? IntPtr.Zero;
        const uint noZOrder = 0x0004, noActivate = 0x0010;
        if (handle == IntPtr.Zero || !SetWindowPos(handle, IntPtr.Zero, area.Right - width, top, width, height, noZOrder | noActivate))
        {
            Position = new PixelPoint(area.Right - width, top);
            return;
        }
        var shape = CreateRectRgn(width - Pixels(frameWidth), 0, width, height);
        if (SetWindowRgn(handle, shape, true) == 0) DeleteObject(shape); // 渡せた時は Windows が片付ける
    }

    private static double MostWidth(Screen screen) =>
        Math.Max(MinFrameWidth, Math.Min(1200, screen.WorkingArea.Width / screen.Scaling * 0.92));

    [DllImport("gdi32.dll")] private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr item);
    [DllImport("user32.dll")] private static extern int SetWindowRgn(IntPtr window, IntPtr shape, bool redraw);
    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
}
