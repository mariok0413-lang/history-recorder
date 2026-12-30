# 公開中の版から新しい版への更新、アンインストール、入れ直しを確かめる（作り物の記録だけを使う）
param([string]$Old, [string]$New, [string]$Version, [string]$Out)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class K { [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, IntPtr e); public static void Keys(params byte[] ks) { foreach (var k in ks) keybd_event(k, 0, 0, IntPtr.Zero); Array.Reverse(ks); foreach (var k in ks) keybd_event(k, 0, 2, IntPtr.Zero); } }'
$script:failed = 0
function Say($t) { $t | Tee-Object "$Out\log.txt" -Append | Out-Host }
function Check($name, $ok) { if ($ok) { Say "OK $name" } else { Say "NG $name"; $script:failed++ } }
function Shot($name) { $s = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $b = New-Object Drawing.Bitmap $s.Width, $s.Height; $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save("$Out\$name.png"); $g.Dispose(); $b.Dispose() }
function Wait-For($seconds, $test) { foreach ($i in 1..($seconds * 2)) { if (& $test) { return $true }; Start-Sleep -m 500 }; $false }
function Press($process, $names) {
  $script:hit = $null
  $c = New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $process
  $null = Wait-For 20 { foreach ($w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $c)) { foreach ($e in $w.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) {
    if ($names -contains $e.Current.Name -and $e.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and $e.Current.IsEnabled -and -not $e.Current.IsOffscreen) { $script:hit = $e; return $true } } }; $false }
  if (-not $script:hit) { Say "NG ボタンが見つからない：$names"; Shot 'missing-button'; throw 'ボタンが見つからない' }
  $script:hit.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); $script:hit = $null
}
$dir = "$env:LOCALAPPDATA\Programs\HistoryRecorder"; $exe = "$dir\HistoryRecorder.exe"; $data = "$env:APPDATA\HistoryRecorder"
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; $reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\HistoryRecorder'
$link = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\History Recorder.lnk"
function Running { @(Get-Process HistoryRecorder -ErrorAction SilentlyContinue) }
function Auto { (Get-ItemProperty $run -ErrorAction SilentlyContinue).HistoryRecorder }
function Installed { if (Test-Path $exe) { (Get-Item $exe).VersionInfo.FileVersion } }

# 1. 公開中の版を入れる
$p = Start-Process $Old -ArgumentList '/update' -PassThru
Check '前の版が入る' (Wait-For 60 { $p.HasExited -and (Running).Count -eq 1 })
Say "前の版：$(Installed)"
Start-Sleep 3; Running | Stop-Process -Force; Start-Sleep 1

# 2. 前の版で使っていた状態を作る（最初の値と違う設定、記録、画像、自動起動）
$day = Get-Date; $log = "$data\logs\$($day.AddDays(-1).ToString('yyyy-MM-dd')).jsonl"
New-Item -ItemType Directory -Force "$data\logs", "$data\img" | Out-Null
$lines = 1..50 | % { @{ Time = $day.Date.AddDays(-1).AddHours(9).AddMinutes($_).ToString('yyyy-MM-ddTHH:mm:ss.fff'); Kind = 3; AppName = 'chrome'; WindowTitle = '見本の窓'; Summary = "「ボタン $_」をクリック"; Detail = "ボタン $_"; ImageFile = 's1.png' } | ConvertTo-Json -Compress }
[IO.File]::WriteAllLines($log, [string[]]$lines)
$b = New-Object Drawing.Bitmap 200, 120; $b.Save("$data\img\s1.png"); $b.Dispose()
[IO.File]::WriteAllText("$data\settings.json", '{"FirstRunNoticeShown":true,"EdgeShow":false,"EdgeDelayMs":1000,"UseHotkey":true,"HotkeyLetter":"H","GroupMinutes":30,"AutoUpdateCheck":false,"RecordCopy":true,"RecordCut":false,"RecordAllClicks":true,"AutoDeleteDays":90,"ExcludedApps":["SampleSecret"]}')
if (-not (Test-Path $run)) { New-Item $run -Force | Out-Null }
Set-ItemProperty $run HistoryRecorder "`"$exe`" /autostart"
$logHash = (Get-FileHash $log).Hash; $imgHash = (Get-FileHash "$data\img\s1.png").Hash
Start-Process $exe; Start-Sleep 4
Check '更新の前に、前の版が動いている' ((Running).Count -eq 1)

# 3. アプリの中から更新した時と同じ形で、新しいインストーラーを動かす
$p = Start-Process $New -ArgumentList '/update' -PassThru
Start-Sleep 2; Shot '1-updating'
Check '更新が終わり、新しい版が開く' (Wait-For 60 { $p.HasExited -and (Running).Count -eq 1 })
Start-Sleep 4; Say "更新した後：$(Installed)"
Check '本体の版' ((Installed) -like "$Version*")
Check '「アプリと機能」の版' ((Get-ItemProperty $reg).DisplayVersion -eq $Version)
Check '記録がそのまま' ((Get-FileHash $log).Hash -eq $logHash)
Check '画像がそのまま' ((Get-FileHash "$data\img\s1.png").Hash -eq $imgHash)
Check '自動起動がそのまま（ログインした時にパネルは出さない）' ((Auto) -eq "`"$exe`" /autostart")
Check '古い本体が残っていない' (-not (Test-Path "$exe.old"))
[K]::Keys(0x11, 0x12, 0x48); Start-Sleep 3; Shot '2-updated-panel'
# タイムラインに切り替えて、設定が保存し直される時に前の設定が残るか
Press (Running)[0].Id @('タイムライン'); Start-Sleep 2; Shot '3-updated-timeline'
$s = Get-Content "$data\settings.json" -Raw -Encoding UTF8 | ConvertFrom-Json
Check '見せ方が保存される' ($s.Look -eq 'Timeline')
Check '前の設定がそのまま' (-not $s.EdgeShow -and $s.EdgeDelayMs -eq 1000 -and $s.GroupMinutes -eq 30 -and -not $s.AutoUpdateCheck -and -not $s.RecordCut -and $s.RecordAllClicks -and $s.AutoDeleteDays -eq 90 -and "$($s.ExcludedApps)" -eq 'SampleSecret')

# 4. アンインストール。記録は残る
$p = Start-Process "$dir\uninstall.exe" -ArgumentList '/uninstall' -PassThru; Start-Sleep 3; Shot '4-uninstall'
Press $p.Id @('アンインストール', 'Uninstall')
Check 'アンインストールで本体が消える' (Wait-For 40 { -not (Test-Path $dir) })
Check 'アプリが止まる' ((Running).Count -eq 0)
Check '登録とショートカットと自動起動が消える' (-not (Test-Path $reg) -and -not (Test-Path $link) -and -not (Auto))
Check '記録は残る' ((Get-FileHash $log).Hash -eq $logHash)

# 5. 初めて入れる時と同じ、画面のボタンを押す入れ方。自動起動の登録場所も、まだ無い形にする
Remove-Item $run -Recurse -Force
$p = Start-Process $New -PassThru; Start-Sleep 5; Shot '5-install'
$c = New-Object Windows.Automation.AndCondition (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $p.Id), (New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ControlTypeProperty), ([Windows.Automation.ControlType]::CheckBox))
$box = @([Windows.Automation.AutomationElement]::RootElement.FindAll('Descendants', $c) | Where-Object { @('ログイン時に自動で起動', 'Start automatically when you log in') -contains $_.Current.Name })[0].GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
Check '自動起動は、最初はオフ' ("$($box.Current.ToggleState)" -eq 'Off')
$box.Toggle()
Press $p.Id @('インストール', 'Install'); Start-Sleep 5; Shot '6-done'
Press $p.Id @('完了', 'Done')
Check '入れ直した版が開く' (Wait-For 30 { $p.HasExited -and (Running).Count -eq 1 })
Check '登録場所が無くても、選んだ自動起動がオンになる' ((Auto) -eq "`"$exe`" /autostart")
Check 'スタートメニューにある' (Test-Path $link)
Start-Sleep 3; Check '開いたまま落ちない' ((Running).Count -eq 1)
Running | Stop-Process -Force
Say "失敗：$script:failed"
if ($script:failed) { throw "確認で $script:failed 件失敗した" }
