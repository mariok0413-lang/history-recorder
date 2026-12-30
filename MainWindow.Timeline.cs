using Avalonia.Controls;

namespace HistoryRecorder;

/// <summary>ツリーとタイムラインの切り替えと、タイムラインに出す物の用意。</summary>
public partial class MainWindow
{
    /// <summary>日付の一覧のための集計。タイムラインを初めて出した時に読み、後は記録のたびに足す</summary>
    private DayTally? _tally;
    private bool _tallying;
    private int _recorded, _tallyTurn;
    /// <summary>タイムラインの詳細から来た時に、ツリーをその10分間だけにしている日と時刻（0時からの分）</summary>
    private (DateTime Day, int Start)? _focus;

    private void InitTimeline()
    {
        (AppSettings.ShowTimeline ? TimelineLookButtonEl : TreeLookButtonEl).IsChecked = true;
        _look.Jump(AppSettings.ShowTimeline ? 1 : 0);
        TimelineLookButtonEl.IsCheckedChanged += (_, _) => SetLook(TimelineLookButtonEl.IsChecked == true);
        TimelineEl.DayChosen += day =>
        {
            _shownDay = day;
            Reload();
        };
        TimelineEl.TreeAsked += ev =>
        {
            // 詳細に出ていた記録だけを、全部開いて見せる
            _focus = (ev.Time.Date, (ev.Time.Hour * 60 + ev.Time.Minute) / Timeline.Step * Timeline.Step);
            ApplyFilter();
            TreeLookButtonEl.IsChecked = true;
        };
        this.FindControl<Button>("FocusAllButton")!.Click += (_, _) => ShowAll();
    }

    /// <summary>10分間だけの表示の条件。絞り込みもそのまま効かせる。</summary>
    private TreeBuildOptions FocusOptions()
    {
        var options = CurrentBuildOptions();
        var start = _focus?.Start ?? 0;
        options.GroupMinutes = Timeline.Step;
        options.FromMinutes = Math.Max(start, options.FromMinutes ?? 0);
        options.UntilMinutes = Math.Min(start + Timeline.Step - 1, options.UntilMinutes ?? 1439);
        options.EverySwitch = true;
        return options;
    }

    private void ShowFocusBar()
    {
        var bar = this.FindControl<Fold>("FocusBar")!;
        if (_focus is { } focus)
        {
            var options = FocusOptions();
            this.FindControl<TextBlock>("FocusText")!.Text =
                $"{new TimeSlot { Start = focus.Start }.Label} の{_dayEvents.Count(options.Accepts)}件を表示中";
        }
        bar.IsOpen = _focus != null && AppSettings.ShowTimeline == false;
    }

    /// <summary>10分間だけの表示をやめて、その日の全部に戻る。見ていた時刻が見える所まで送る。</summary>
    private void ShowAll()
    {
        if (_focus == null) return;
        var options = FocusOptions();
        var newest = _dayEvents.Where(options.Accepts).Select(e => (DateTime?)e.Time).Max();
        _focus = null;
        ApplyFilter();
        if (newest is { } time) HistoryTreeEl.Reveal(TreeBuilder.Heading(time, AppSettings.GroupMinutes).Key);
    }

    private void SetLook(bool timeline)
    {
        if (AppSettings.ShowTimeline == timeline) return;
        AppSettings.SetShowTimeline(timeline);
        TimelineEl.Unpin();
        if (timeline && _focus != null)
        {
            _focus = null;
            ApplyFilter();
        }
        ShowFocusBar();
        ShowTimeline();
        _look.To(timeline ? 1 : 0, Spring.Standard);
        AdjustWidth();
    }

    private void CountRecorded(HistoryEvent ev)
    {
        _recorded++;
        _tally?.Add(ev.Time, ev.AppName, ev.Kind);
    }

    /// <summary>記録を消した後など、集計を始めからやり直す時。</summary>
    private void ReloadDays()
    {
        _tally = null;
        _tallyTurn++;
        if (AppSettings.ShowTimeline) _ = LoadDaysAsync();
    }

    private async Task LoadDaysAsync()
    {
        if (_tallying) return;
        _tallying = true;
        try
        {
            // 読んでいる間に記録が増えたり消えたりしたら、数え直す
            for (var tries = 0; tries < 5; tries++)
            {
                var before = (_recorded, _tallyTurn);
                var tally = await Task.Run(Store.Tally);
                if (before != (_recorded, _tallyTurn) && tries < 4) continue;
                _tally = tally;
                break;
            }
        }
        finally { _tallying = false; }
        ShowTimeline();
    }

    private void ShowTimeline()
    {
        if (!AppSettings.ShowTimeline) return;
        if (_tally == null)
        {
            _ = LoadDaysAsync();
            return;
        }
        var filter = CurrentBuildOptions();
        // 今日と表示中の日は、記録がなくても選べるように並べる
        var days = _tally.Days(filter);
        foreach (var day in new[] { DateTime.Today, _shownDay.Date })
            if (days.All(d => d.Day != day)) days.Add(new DayCount(day, 0));
        TimelineEl.Show(days.OrderByDescending(d => d.Day).ToList(),
            Timeline.Slots(_dayEvents, filter, _tally.Hours ?? (9, 18)), _shownDay);
    }
}
