namespace HistoryRecorder;

/// <summary>
/// 2本指の左右スワイプを、日付の切り替えとして読む（Mac版の Core/DaySwipe.swift と同じ決まり）。
/// 1回のスワイプで進むのは1日だけ。Windows では指を離した合図が来ないので、
/// 間が空いた時・向きが変わった時・弱まった勢いが急に強くなった時を、次のスワイプの始まりと見る。
/// </summary>
public sealed class DaySwipe
{
    /// <summary>切り替わるまでの量（1 はマウスのホイール1目盛り分）</summary>
    public const double Distance = 0.6;
    private const long Gap = 200, Settle = 250;

    private double _x, _y, _low = double.MaxValue;
    private long _last = long.MinValue / 2, _doneAt;
    private int _done;

    /// <summary>動き始めの向きで決める。縦に送っている途中で少し横にずれても、日付は変えない。</summary>
    public bool? IsSideways { get; private set; }

    private void Begin() => (_x, _y, _low, _done, IsSideways) = (0, 0, double.MaxValue, 0, null);

    /// <summary>進むタブの数。1 は右隣（前の日）、-1 は左隣（新しい日）、0 はそのまま。</summary>
    public int Move(double x, double y, long now)
    {
        if (now - _last > Gap) Begin();
        _last = now;
        if (_done != 0 && x != 0)
        {
            var size = Math.Abs(x);
            var turned = Math.Sign(x) == _done && size >= 0.05;
            var again = now - _doneAt > Settle && size > Math.Max(_low * 3, 0.1);
            if (turned || again) Begin();
            else if (now - _doneAt > Settle) _low = Math.Min(_low, size);
        }
        _x += x;
        _y += y;
        if (IsSideways == null && Math.Abs(_x) + Math.Abs(_y) >= 0.1) IsSideways = Math.Abs(_x) > Math.Abs(_y);
        if (IsSideways != true || _done != 0 || Math.Abs(_x) < Distance) return 0;
        _doneAt = now;
        return _done = _x < 0 ? 1 : -1;
    }
}
