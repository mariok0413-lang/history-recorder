using Avalonia.Controls;
using Avalonia.Markup.Xaml;

namespace HistoryRecorder;

/// <summary>初めて起動した時に1回だけ出す知らせ。</summary>
public partial class NoticeWindow : Window
{
    public NoticeWindow()
    {
        AvaloniaXamlLoader.Load(this);
        this.FindControl<Button>("OkButton")!.Click += (_, _) => Close();
    }
}
