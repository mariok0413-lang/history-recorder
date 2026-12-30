namespace HistoryRecorder;

/// <summary>ツリーとタイムラインの切り替えと、タイムラインに出す物の用意。</summary>
public partial class MainWindow
{
    /// <summary>日付の一覧のための集計。タイムラインを初めて出した時に読み、後は記録のたびに足す</summary>
    private DayTally? _tally;
    private bool _tallying;
    private int _recorded, _tallyTurn;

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
            TreeLookButtonEl.IsChecked = true;
            HistoryTreeEl.Reveal(TreeBuilder.Heading(ev.Time, AppSettings.GroupMinutes).Key);
        };
    }

    private void SetLook(bool timeline)
    {
        if (AppSettings.ShowTimeline == timeline) return;
        AppSettings.SetShowTimeline(timeline);
        TimelineEl.Unpin();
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
