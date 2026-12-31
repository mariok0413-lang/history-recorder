using Avalonia.Controls;
using Avalonia.Media;

namespace HistoryRecorder;

/// <summary>レビューの画面と、使い始めて2週間後に一度だけ出す案内（Mac版の ReviewView.swift と同じ）。</summary>
public partial class MainWindow
{
    private int _stars;
    private string _reviewKind = "";
    private bool _reviewSending, _unrated, _reviewFailed;
    private DateTime? _reviewCheckedOn;
    private readonly List<Button> _starButtons = new(), _kindButtons = new();

    private Control ReviewViewEl => this.FindControl<Control>("ReviewView")!;
    private Fold ReviewBannerEl => this.FindControl<Fold>("ReviewBanner")!;
    private Fold ReviewMessageBarEl => this.FindControl<Fold>("ReviewMessageBar")!;
    private TextBox ReviewTextEl => this.FindControl<TextBox>("ReviewText")!;

    private void InitReview()
    {
        var open = this.FindControl<Button>("ReviewButton")!;
        open.IsVisible = Review.IsAvailable;
        open.Click += (_, _) => ShowReview();
        this.FindControl<Button>("ReviewNoticeOpenButton")!.Click += (_, _) => ShowReview();
        this.FindControl<Button>("ReviewNoticeCloseButton")!.Click += (_, _) =>
        {
            FinishReviewNotice();
            ShowReviewMessage("本案内は今回限りとなりますが、上部の「レビュー」からいつでも送信可能です。");
        };
        this.FindControl<Button>("ReviewBackButton")!.Click += (_, _) => CloseSettings();
        this.FindControl<Button>("ReviewCancelButton")!.Click += (_, _) => CloseSettings();
        this.FindControl<Button>("ReviewSendButton")!.Click += async (_, _) => await SendReviewAsync();

        var stars = this.FindControl<StackPanel>("ReviewStars")!;
        for (var i = 1; i <= 5; i++)
        {
            var n = i;
            var star = new Button { Content = new TextBlock { Classes = { "icon" }, FontSize = 26 } };
            star.Classes.Add("plain");
            Avalonia.Automation.AutomationProperties.SetName(star, $"星{n}つ");
            star.Click += (_, _) => { _stars = n; _unrated = false; PaintReview(); };
            _starButtons.Add(star);
            stars.Children.Add(star);
        }
        var kinds = this.FindControl<StackPanel>("ReviewKinds")!;
        foreach (var kind in Review.Kinds)
        {
            var button = new Button { Content = new TextBlock { Text = kind } };
            button.Classes.Add("chip");
            Avalonia.Automation.AutomationProperties.SetName(button, kind);
            button.Click += (_, _) => { _reviewKind = _reviewKind == kind ? "" : kind; PaintReview(); };
            _kindButtons.Add(button);
            kinds.Children.Add(button);
        }
        ReviewTextEl.TextChanged += (_, _) => PaintReview();
        ActualThemeVariantChanged += (_, _) => PaintReview();
        PaintReview();
    }

    private void ShowReview()
    {
        _reviewFailed = _unrated = false;
        ReviewMessageBarEl.IsOpen = false;
        PaintReview();
        _settingsOpen = true;
        ShowSide(ReviewViewEl);
        _page.To(1, Spring.Standard);
    }

    private void ShowReviewMessage(string text)
    {
        this.FindControl<TextBlock>("ReviewMessageText")!.Text = text;
        ReviewMessageBarEl.IsOpen = true;
    }

    /// <summary>起動した時と、日付が変わった時に見る。使い始めた日は、最初に一度だけ決めて覚える。</summary>
    private void CheckReviewNotice()
    {
        if (_reviewCheckedOn == DateTime.Today) return;
        _reviewCheckedOn = DateTime.Today;
        if (AppSettings.FirstUse == null)
        {
            var oldest = Store.AllLogFiles().FirstOrDefault();
            AppSettings.SetFirstUse(Review.FirstDay(null, oldest == null ? null
                : DateTime.Parse(Path.GetFileNameWithoutExtension(oldest), System.Globalization.CultureInfo.InvariantCulture), DateTime.Now));
        }
        if (Review.IsAvailable && !AppSettings.ReviewNoticeDone && AppSettings.FirstUse is { } first && Review.IsNoticeDue(first, DateTime.Now)) ReviewBannerEl.IsOpen = true;
    }

    private static int MonthsUsed => AppSettings.FirstUse is { } first ? Review.MonthsBetween(first, DateTime.Now) : 0;

    private void FinishReviewNotice()
    {
        if (!ReviewBannerEl.IsOpen) return;
        ReviewBannerEl.IsOpen = false;
        AppSettings.SetReviewNoticeDone();
    }

    private void PaintReview()
    {
        var text = ReviewTextEl.Text;
        var tooLong = Review.IsTooLong(text);
        for (var i = 0; i < _starButtons.Count; i++)
        {
            var on = i < _stars;
            var icon = (TextBlock)_starButtons[i].Content!;
            icon.Text = on ? "\uE735" : "\uE734";
            icon.Foreground = Palette.Get(on ? "StarBrush" : "SecondaryBrush");
        }
        foreach (var button in _kindButtons) PaintChip(button, ((TextBlock)button.Content!).Text == _reviewKind);
        var count = this.FindControl<TextBlock>("ReviewCount")!;
        count.Text = $"{Review.Normalize(text).Length}／{Review.MaxLength}文字";
        count.Foreground = Palette.Get(tooLong ? "WarningBrush" : "SecondaryBrush");
        this.FindControl<Button>("ReviewSendButton")!.IsEnabled = !tooLong && !_reviewSending;
        this.FindControl<Button>("ReviewCancelButton")!.IsEnabled = !_reviewSending;
        this.FindControl<TextBlock>("ReviewWarning")!.Text = tooLong ? $"⚠ メッセージは{Review.MaxLength}文字以内で入力してください。"
            : _unrated ? "⚠ 評価を選択してください。"
            : _reviewFailed ? "⚠ 送信できませんでした。あとでやり直してください"
            : "";
    }

    private async Task SendReviewAsync()
    {
        if (_reviewSending) return;
        _unrated = _stars == 0;
        _reviewFailed = false;
        if (_unrated)
        {
            PaintReview();
            return;
        }
        _reviewSending = true;
        PaintReview();
        var ok = await new Review(_stars, _reviewKind, ReviewTextEl.Text ?? "", MonthsUsed).SendAsync();
        _reviewSending = false;
        _reviewFailed = !ok;
        if (ok)
        {
            (_stars, _reviewKind, ReviewTextEl.Text) = (0, "", "");
            FinishReviewNotice();
            ShowReviewMessage("ご協力ありがとうございました。レビューを送信しました。");
            // 送っている間に設定へ移っていたら、そのままにする
            if (_settingsOpen && _side == ReviewViewEl) CloseSettings();
        }
        PaintReview();
    }
}
