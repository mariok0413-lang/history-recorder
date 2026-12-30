using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;

namespace HistoryRecorderSetup;

public static class Paths
{
    public static string InstallDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Programs", "HistoryRecorder");

    public static string AppExe => Path.Combine(InstallDir, "HistoryRecorder.exe");
    public static string UninstallExe => Path.Combine(InstallDir, "uninstall.exe");

    public static string ShortcutPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "Microsoft", "Windows", "Start Menu", "Programs", "History Recorder.lnk");

    // 記録データの場所。アンインストールでは絶対に消さない。
    public static string DataDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "HistoryRecorder");

    public const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public const string RunValueName = "HistoryRecorder";
    public const string UninstallKeyPath =
        @"Software\Microsoft\Windows\CurrentVersion\Uninstall\HistoryRecorder";
    // 版番号は csproj の <Version> だけで決める
    public static string DisplayVersion => typeof(Paths).Assembly.GetName().Version!.ToString(3);
}

public static class Installer
{
    // Steps are reported through `progress` as (fraction, logLine).
    public static async Task InstallAsync(
        bool autoStart, bool startMenu,
        IProgress<(double Fraction, string? Log)> progress)
    {
        await Task.Run(() =>
        {
            var step = 0;
            const int totalSteps = 6;
            void Report(string log)
            {
                step++;
                progress.Report(((double)step / totalSteps, log));
            }

            // 0. 前の版が動いていたら先に終了させる（動いたまま入れると、
            // 新しい方が二重起動防止ですぐ終わる／記録が二重になるため）
            var wasRunning = false;
            foreach (var proc in Process.GetProcessesByName("HistoryRecorder"))
            {
                wasRunning = true;
                try { proc.Kill(); proc.WaitForExit(3000); } catch { /* ignore */ }
                proc.Dispose();
            }
            if (wasRunning) progress.Report((0, Strings.StepStopApp));

            // 1. Install directory
            Directory.CreateDirectory(Paths.InstallDir);
            Report(Strings.StepPrepare);

            // 2. Payload exe (embedded resource)
            WritePayloadWithRetry(Paths.AppExe);
            Report(Strings.StepPayload);

            // 3. uninstall.exe = a copy of this setup exe
            var self = Environment.ProcessPath
                ?? throw new InvalidOperationException("cannot locate setup exe path");
            CopyFileWithRetry(self, Paths.UninstallExe);
            Report(Strings.StepUninstaller);

            // 4. Start Menu shortcut
            if (startMenu)
            {
                ShellLink.CreateShortcut(Paths.ShortcutPath, Paths.AppExe, Paths.InstallDir,
                    "History Recorder");
            }
            Report(Strings.StepShortcut);

            // 5. Auto-start: only when the user chose it in the setup
            using (var run = Registry.CurrentUser.CreateSubKey(Paths.RunKeyPath))
            {
                if (run is not null)
                {
                    if (autoStart)
                        run.SetValue(Paths.RunValueName, $"\"{Paths.AppExe}\" /autostart"); // アプリの設定でオンにした時と同じ形（パネルは出さない）
                    else
                        run.DeleteValue(Paths.RunValueName, throwOnMissingValue: false);
                }
            }
            Report(Strings.StepAutoStart);

            // 6. Uninstall registration (Apps & features)
            using (var key = Registry.CurrentUser.CreateSubKey(Paths.UninstallKeyPath))
            {
                key.SetValue("DisplayName", "History Recorder");
                key.SetValue("DisplayVersion", Paths.DisplayVersion);
                key.SetValue("Publisher", "History Recorder");
                key.SetValue("InstallLocation", Paths.InstallDir);
                key.SetValue("DisplayIcon", Paths.AppExe);
                key.SetValue("UninstallString", $"\"{Paths.UninstallExe}\" /uninstall");
                key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
            }
            Report(Strings.StepRegister);

            TryDeleteFile(Paths.AppExe + ".old");
            TryDeleteFile(Paths.UninstallExe + ".old");
        });
    }

    // --- File writes with retry (same approach as StowBoard's setup:
    // a scanner may briefly hold a just-written file open; retry, and
    // if the destination stays locked, rename it aside first). ---
    internal const int CopyMaxAttempts = 5;
    internal static readonly TimeSpan CopyRetryDelay = TimeSpan.FromMilliseconds(500);

    internal static void ReplaceFileWithRetry(string dest, Action write)
    {
        var movedAside = false;
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                write();
                return;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                if (attempt >= CopyMaxAttempts) throw;
                if (!movedAside)
                {
                    TryMoveAside(dest);
                    movedAside = true;
                }
                Thread.Sleep(CopyRetryDelay);
            }
        }
    }

    private static void CopyFileWithRetry(string source, string dest) =>
        ReplaceFileWithRetry(dest, () => File.Copy(source, dest, overwrite: true));

    private static void WritePayloadWithRetry(string dest) =>
        ReplaceFileWithRetry(dest, () =>
        {
            var asm = typeof(Installer).Assembly;
            using var stream = asm.GetManifestResourceStream("payload.exe")
                ?? throw new InvalidOperationException("payload.exe resource not found");
            using var file = File.Create(dest);
            stream.CopyTo(file);
        });

    private static void TryMoveAside(string path)
    {
        try
        {
            if (!File.Exists(path)) return;
            var aside = path + ".old";
            TryDeleteFile(aside);
            File.Move(path, aside);
        }
        catch { /* best effort */ }
    }

    private static void TryDeleteFile(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch { /* ignore: locked or already gone */ }
    }

    public static async Task UninstallAsync(IProgress<string?> progress)
    {
        await Task.Run(() =>
        {
            // Stop the app if it is running.
            foreach (var proc in Process.GetProcessesByName("HistoryRecorder"))
            {
                try { proc.Kill(); proc.WaitForExit(3000); } catch { /* ignore */ }
                proc.Dispose();
            }

            using (var run = Registry.CurrentUser.OpenSubKey(Paths.RunKeyPath, writable: true))
            {
                run?.DeleteValue(Paths.RunValueName, throwOnMissingValue: false);
            }

            try { if (File.Exists(Paths.ShortcutPath)) File.Delete(Paths.ShortcutPath); }
            catch { /* ignore */ }

            try { Registry.CurrentUser.DeleteSubKeyTree(Paths.UninstallKeyPath, throwOnMissingSubKey: false); }
            catch { /* ignore */ }

            // NOTE: Paths.DataDir (%AppData%\HistoryRecorder) is the user's
            // recorded data and is intentionally left untouched.

            try { if (File.Exists(Paths.AppExe)) File.Delete(Paths.AppExe); } catch { /* cmd will retry */ }

            progress.Report(Strings.UninstallDone);

            // Windows が忙しいと、この画面が閉じるのが遅れて消せないことがあるので、消えるまで何度か試す。
            // 消えたらすぐ終える（続けて入れ直された物を消さないため）
            var dir = $"\"{Paths.InstallDir}\"";
            var cmd = $"for /l %i in (1,1,15) do @if exist {dir} (ping 127.0.0.1 -n 3 > nul & rmdir /s /q {dir}) else exit";
            Process.Start(new ProcessStartInfo
            {
                FileName = "cmd.exe",
                Arguments = $"/c {cmd}",
                WorkingDirectory = Path.GetTempPath(), // 消すフォルダの中で動いていると、フォルダだけ残る
                CreateNoWindow = true,
                UseShellExecute = false,
                WindowStyle = ProcessWindowStyle.Hidden,
            });
        });
    }
}

// Minimal IShellLink COM interop for creating the Start Menu shortcut.
internal static class ShellLink
{
    public static void CreateShortcut(string lnkPath, string targetPath, string workingDir, string description)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(lnkPath)!);
        var link = (IShellLink)new ShellLinkClass();
        link.SetPath(targetPath);
        link.SetWorkingDirectory(workingDir);
        link.SetDescription(description);
        link.SetIconLocation(targetPath, 0);
        ((IPersistFile)link).Save(lnkPath, true);
        Marshal.ReleaseComObject(link);
    }

    [ComImport]
    [Guid("00021401-0000-0000-C000-000000000046")]
    private class ShellLinkClass { }

    [ComImport]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    [Guid("000214F9-0000-0000-C000-000000000046")]
    private interface IShellLink
    {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cchMaxPath, out IntPtr pfd, int fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cchMaxPath);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cchMaxPath);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cchMaxPath);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cchIconPath, out int piIcon);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, int dwReserved);
        void Resolve(IntPtr hwnd, int fFlags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
    }

    [ComImport]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    [Guid("0000010b-0000-0000-C000-000000000046")]
    private interface IPersistFile
    {
        void GetClassID(out Guid pClassID);
        [PreserveSig] int IsDirty();
        void Load([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, uint dwMode);
        void Save([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, [MarshalAs(UnmanagedType.Bool)] bool fRemember);
        void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string pszFileName);
        void GetCurFile([MarshalAs(UnmanagedType.LPWStr)] out string ppszFileName);
    }
}
