using Avalonia;
using Avalonia.Automation;
using Avalonia.Automation.Peers;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>パネルの縁の、幅を変えるためのつまみ。マウスを当てた時だけ見える。</summary>
public sealed class WidthHandle : Control
{
    private readonly Motion _shown;

    private readonly bool _isRow;

    public WidthHandle() : this(false) { }

    /// <summary>isRow は、上下を分ける横長のつまみ。掴めると分かるよう、いつも薄く出しておく</summary>
    public WidthHandle(bool isRow)
    {
        _isRow = isRow;
        Focusable = true;
        Cursor = new Cursor(isRow ? StandardCursorType.SizeNorthSouth : StandardCursorType.SizeWestEast);
        _shown = new Motion(this, 0, _ => InvalidateVisual());
        ToolTip.SetTip(this, "ドラッグで幅を変更、ダブルクリックで自動の幅に戻す");
        AutomationProperties.SetName(this, "パネルの幅");
        PointerEntered += (_, _) => Follow();
        PointerExited += (_, _) => Follow();
        PointerCaptureLost += (_, _) => Follow();
        GotFocus += (_, _) => Follow();
        LostFocus += (_, _) => Follow();
    }

    /// <summary>左右（横長のつまみは上下）のキーで、少しずつ変える時</summary>
    public event Action<double>? Stepped;

    private void Follow() => _shown.To(IsPointerOver || IsKeyboardFocusWithin ? 1 : 0, new Spring(0.2, 0));

    protected override AutomationPeer OnCreateAutomationPeer() => new ControlAutomationPeer(this);

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        var (more, less) = _isRow ? (Key.Up, Key.Down) : (Key.Left, Key.Right);
        if (e.Key != more && e.Key != less) return;
        Stepped?.Invoke(e.Key == more ? 40 : -40);
        e.Handled = true;
    }

    public override void Render(DrawingContext context)
    {
        context.FillRectangle(Brushes.Transparent, new Rect(Bounds.Size)); // 見えない所も、つかめるようにする
        if (_isRow)
        {
            var at = Math.Clamp(_shown.Value, 0, 1);
            void Bar(IBrush brush, double opacity, double width, double height)
            {
                using var _ = context.PushOpacity(opacity);
                context.DrawRectangle(brush, null, new Rect((Bounds.Width - width) / 2, (Bounds.Height - height) / 2, width, height), 2, 2);
            }
            Bar(Palette.Secondary, 0.45 * (1 - at), 36, 3);
            Bar(MainWindow.AccentBrush(), 0.9 * at, 56, 4);
            return;
        }
        using var _ = context.PushOpacity(Math.Clamp(_shown.Value, 0, 1) * 0.9);
        context.DrawRectangle(MainWindow.AccentBrush(), null,
            new Rect((Bounds.Width - 4) / 2, (Bounds.Height - 56) / 2, 4, 56), 2, 2);
    }
}
