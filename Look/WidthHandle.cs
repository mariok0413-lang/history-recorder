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

    public WidthHandle()
    {
        Focusable = true;
        Cursor = new Cursor(StandardCursorType.SizeWestEast);
        _shown = new Motion(this, 0, _ => InvalidateVisual());
        ToolTip.SetTip(this, "ドラッグで幅を変更、ダブルクリックで自動の幅に戻す");
        AutomationProperties.SetName(this, "パネルの幅");
        PointerEntered += (_, _) => Follow();
        PointerExited += (_, _) => Follow();
        PointerCaptureLost += (_, _) => Follow();
        GotFocus += (_, _) => Follow();
        LostFocus += (_, _) => Follow();
    }

    /// <summary>左右のキーで、少しずつ変える時</summary>
    public event Action<double>? Stepped;

    private void Follow() => _shown.To(IsPointerOver || IsKeyboardFocusWithin ? 1 : 0, new Spring(0.2, 0));

    protected override AutomationPeer OnCreateAutomationPeer() => new ControlAutomationPeer(this);

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Key is not (Key.Left or Key.Right)) return;
        Stepped?.Invoke(e.Key == Key.Left ? 40 : -40);
        e.Handled = true;
    }

    public override void Render(DrawingContext context)
    {
        context.FillRectangle(Brushes.Transparent, new Rect(Bounds.Size)); // 見えない所も、つかめるようにする
        using var _ = context.PushOpacity(Math.Clamp(_shown.Value, 0, 1) * 0.9);
        context.DrawRectangle(MainWindow.AccentBrush(), null,
            new Rect((Bounds.Width - 4) / 2, (Bounds.Height - 56) / 2, 4, 56), 2, 2);
    }
}
