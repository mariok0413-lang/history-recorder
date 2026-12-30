using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>App.axaml で決めた色を、コードから使う時の入口。明るい・暗いは自動で選ぶ。</summary>
public static class Palette
{
    public static IBrush Get(string key)
    {
        var app = Application.Current;
        return app != null && app.TryGetResource(key, app.ActualThemeVariant, out var found) && found is IBrush brush
            ? brush : Brushes.Gray;
    }

    public static IBrush Text => Get("TextBrush");
    public static IBrush Secondary => Get("SecondaryBrush");
    public static IBrush Danger => Get("DangerBrush");
    public static IBrush Recording => Get("RecordingBrush");
}

/// <summary>開くと回る矢印。閉じている時の向きは StartAngle で決める（0＝右、90＝下）。</summary>
public sealed class Chevron : Control
{
    public static readonly StyledProperty<bool> IsOpenProperty = AvaloniaProperty.Register<Chevron, bool>(nameof(IsOpen));
    public static readonly StyledProperty<IBrush?> BrushProperty = AvaloniaProperty.Register<Chevron, IBrush?>(nameof(Brush));
    public static readonly StyledProperty<double> StartAngleProperty = AvaloniaProperty.Register<Chevron, double>(nameof(StartAngle));
    public static readonly StyledProperty<double> TurnProperty = AvaloniaProperty.Register<Chevron, double>(nameof(Turn), 90);

    private readonly Motion _turn;

    static Chevron() => AffectsRender<Chevron>(BrushProperty, StartAngleProperty);

    public Chevron()
    {
        Width = Height = 10;
        _turn = new Motion(this, 0, _ => InvalidateVisual());
    }

    public bool IsOpen { get => GetValue(IsOpenProperty); set => SetValue(IsOpenProperty, value); }
    public IBrush? Brush { get => GetValue(BrushProperty); set => SetValue(BrushProperty, value); }
    public double StartAngle { get => GetValue(StartAngleProperty); set => SetValue(StartAngleProperty, value); }
    public double Turn { get => GetValue(TurnProperty); set => SetValue(TurnProperty, value); }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == IsOpenProperty) _turn.To(IsOpen ? 1 : 0, Spring.Standard);
    }

    public override void Render(DrawingContext context)
    {
        var pen = new Pen(Brush ?? Palette.Secondary, 1.7, lineCap: PenLineCap.Round, lineJoin: PenLineJoin.Round);
        var angle = (StartAngle + Turn * _turn.Value) * Math.PI / 180;
        using (context.PushTransform(Matrix.CreateRotation(angle) * Matrix.CreateTranslation(Bounds.Width / 2, Bounds.Height / 2)))
        {
            var shape = new StreamGeometry();
            using (var g = shape.Open())
            {
                g.BeginFigure(new Point(-1.8, -3.8), false);
                g.LineTo(new Point(2, 0));
                g.LineTo(new Point(-1.8, 3.8));
                g.EndFigure(false);
            }
            context.DrawGeometry(null, pen, shape);
        }
    }
}

/// <summary>中身を、上から広げて出し、上へたたんでしまう入れ物。中身の高さが変わった時も滑らかに合わせる。</summary>
public sealed class Fold : Decorator
{
    public static readonly StyledProperty<bool> IsOpenProperty = AvaloniaProperty.Register<Fold, bool>(nameof(IsOpen));

    private readonly Motion _height;
    private double _full;
    private bool _queued;

    public Fold()
    {
        ClipToBounds = true;
        IsVisible = false;
        _height = new Motion(this, 0, _ => InvalidateMeasure());
    }

    public bool IsOpen { get => GetValue(IsOpenProperty); set => SetValue(IsOpenProperty, value); }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property != IsOpenProperty) return;
        if (IsOpen) IsVisible = true;
        InvalidateMeasure();
        Follow();
    }

    protected override Size MeasureOverride(Size available)
    {
        if (Child == null) return default;
        Child.Measure(new Size(available.Width, double.PositiveInfinity));
        _full = Child.DesiredSize.Height;
        if (Math.Abs(_height.Target - (IsOpen ? _full : 0)) > 0.5) Follow();
        var shown = Math.Max(0, _height.Value);
        Opacity = _full > 0 ? Math.Clamp(shown / _full, 0, 1) : 0;
        return new Size(Child.DesiredSize.Width, shown);
    }

    protected override Size ArrangeOverride(Size size)
    {
        Child?.Arrange(new Rect(0, 0, size.Width, Math.Max(_full, size.Height)));
        return size;
    }

    /// <summary>大きさを測っている最中には動かし始められないので、測り終わってから動かす。</summary>
    private void Follow()
    {
        if (_queued) return;
        _queued = true;
        Dispatcher.UIThread.Post(() =>
        {
            _queued = false;
            _height.To(IsOpen ? _full : 0, Spring.Standard, () => { if (!IsOpen) IsVisible = false; });
        }, DispatcherPriority.Loaded);
    }
}
