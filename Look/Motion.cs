using System.Diagnostics;
using System.Runtime.InteropServices;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Threading;

namespace HistoryRecorder;

/// <summary>緩急のつけ方。Mac版の spring / smooth と同じ式なので、同じ数字なら同じ動きになる。</summary>
public readonly record struct Spring(double Duration, double Bounce)
{
    /// <summary>パネルが滑り出る時（ほんの少し行き過ぎて戻る）</summary>
    public static readonly Spring SlideIn = new(0.5, 0.16);
    /// <summary>パネルが引っ込む時</summary>
    public static readonly Spring SlideOut = new(0.34, 0);
    /// <summary>枝の開閉、画像の拡大・縮小、画面の切り替え</summary>
    public static readonly Spring Standard = new(0.42, 0.04);

    /// <summary>始めてからの秒数を、進んだ割合（0〜1。少し1を超えることがある）にする。</summary>
    public double At(double t)
    {
        if (t <= 0) return 0;
        var omega = 2 * Math.PI / Duration;
        var zeta = 1 - Bounce;
        if (zeta >= 1) return 1 - (1 + omega * t) * Math.Exp(-omega * t);
        var damped = omega * Math.Sqrt(1 - zeta * zeta);
        return 1 - Math.Exp(-zeta * omega * t)
            * (Math.Cos(damped * t) + zeta * omega / damped * Math.Sin(damped * t));
    }

    /// <summary>見た目では止まったと言える時間</summary>
    public double Settle => Duration * 1.7;
}

/// <summary>
/// 1つの数を、画面の書き換えに合わせて滑らかに動かす。途中で行き先を変えても、今の所から続ける。
/// 画面の書き換えの合図が来ない PC でも必ず終わるよう、タイマーでも見張る。
/// </summary>
public sealed class Motion
{
    private readonly Visual _owner;
    private readonly Action<double> _step;
    private readonly Stopwatch _clock = new();
    private DispatcherTimer? _guard;
    private Spring _spring;
    private double _from;
    private Action? _done;
    private int _run;
    private bool _warm;
    private long _lastTick;

    public Motion(Visual owner, double value, Action<double> step)
    {
        (_owner, Value, Target, _step) = (owner, value, value, step);
    }

    public double Value { get; private set; }
    public double Target { get; private set; }
    public bool Running { get; private set; }

    /// <summary>動かさずに、その場で値を変える。</summary>
    public void Jump(double value)
    {
        Stop();
        Target = Value = value;
        _step(value);
    }

    public void To(double target, Spring spring, Action? done = null)
    {
        if (Running && target == Target)
        {
            _done = done ?? _done;
            return;
        }
        Stop();
        Target = target;
        if (Math.Abs(target - Value) < 0.0005 || Reduced || !_owner.IsEffectivelyVisible
            || TopLevel.GetTopLevel(_owner) == null)
        {
            Value = target;
            _step(target);
            done?.Invoke();
            return;
        }
        (_from, _spring, _done, Running) = (Value, spring, done, true);
        _warm = false;
        _clock.Reset(); // 最初の1枚が出た所から数える（出るまでの待ちで、動きの頭が飛ばないように）
        _lastTick = Environment.TickCount64;
        var run = _run;
        _guard = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(50) };
        _guard.Tick += (_, _) => { if (run == _run && Environment.TickCount64 - _lastTick > 80) Tick(run); };
        _guard.Start();
        Ask(run);
    }

    private void Ask(int run) => TopLevel.GetTopLevel(_owner)?.RequestAnimationFrame(_ =>
    {
        if (run != _run) return;
        Tick(run);
        if (run == _run) Ask(run);
    });

    private void Tick(int run)
    {
        _lastTick = Environment.TickCount64;
        if (!_warm)
        {
            // 初めて出す物は、描くのに時間がかかる。始めの形で1枚描いてから、時計を動かす
            _warm = true;
            _step(Value);
            return;
        }
        if (!_clock.IsRunning) _clock.Start();
        var t = _clock.Elapsed.TotalSeconds;
        var ended = t >= _spring.Settle;
        Value = ended ? Target : _from + (Target - _from) * _spring.At(t);
        if (!ended)
        {
            _step(Value);
            return;
        }
        var done = _done;
        Stop();
        _step(Value);
        done?.Invoke();
    }

    private void Stop()
    {
        _run++;
        _guard?.Stop();
        _guard = null;
        _done = null;
        Running = false;
    }

    /// <summary>Windows の設定で「アニメーション効果」を切っている人には、動かさずに見せる。</summary>
    public static bool Reduced
    {
        get
        {
            try { return SystemParametersInfo(0x1042, 0, out var on, 0) && on == 0; }
            catch { return false; }
        }
    }

    [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW")]
    private static extern bool SystemParametersInfo(uint action, uint param, out int value, uint flags);
}
