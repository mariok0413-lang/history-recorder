using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;

namespace HistoryRecorderSetup;

public partial class App : Application
{
    public override void Initialize()
    {
        Name = "History Recorder Setup";
        AvaloniaXamlLoader.Load(this);
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            var args = desktop.Args ?? Array.Empty<string>();
            var uninstall = args.Any(a =>
                string.Equals(a, "/uninstall", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(a, "--uninstall", StringComparison.OrdinalIgnoreCase));
            var update = args.Any(a =>
                string.Equals(a, "/update", StringComparison.OrdinalIgnoreCase));
            desktop.MainWindow = new MainWindow(uninstall, update);
        }
        base.OnFrameworkInitializationCompleted();
    }
}
