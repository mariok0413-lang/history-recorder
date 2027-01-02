# 作り物の記録を置いて History Recorder を動かし、画面を写す（自動の確認用。人の記録は使わない）
param([string]$Exe, [string]$Out, [string]$Part = "a")
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Drawing; using System.Drawing.Imaging;
using System.Runtime.InteropServices; using System.Threading;
public static class Look {
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, uint x, uint y, int d, IntPtr e);
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
  [DllImport("user32.dll")] static extern bool SystemParametersInfoW(uint a, uint p, IntPtr v, uint f);
  public static void Prepare() { SetProcessDPIAware(); SystemParametersInfoW(0x1043, 0, (IntPtr)1, 0); }
  public static Rectangle Screen { get { return System.Windows.Forms.Screen.PrimaryScreen.Bounds; } }
  public static void Move(int x, int y) { var s = Screen; mouse_event(0x8001, (uint)Math.Ceiling(x * 65536.0 / s.Width) + 8, (uint)Math.Ceiling(y * 65536.0 / s.Height) + 8, 0, IntPtr.Zero); Thread.Sleep(40); }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeoutW(IntPtr w, uint m, IntPtr p, string l, uint f, uint t, out IntPtr r);
  [StructLayout(LayoutKind.Sequential)] struct P { public int X, Y; }
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(P p);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint pid);
  public static int Owner(int x, int y) { uint pid; GetWindowThreadProcessId(WindowFromPoint(new P { X = x, Y = y }), out pid); return (int)pid; }
  public static void Told() { IntPtr r; SendMessageTimeoutW((IntPtr)0xffff, 0x1A, IntPtr.Zero, "ImmersiveColorSet", 2, 500, out r); }
  public static void Click(int x, int y) { Move(x, y); Thread.Sleep(60); mouse_event(2, 0, 0, 0, IntPtr.Zero); Thread.Sleep(30); mouse_event(4, 0, 0, 0, IntPtr.Zero); }
  public static void Hold(bool down) { mouse_event(down ? 2u : 4u, 0, 0, 0, IntPtr.Zero); }
  public static void Drag(int x, int y, int to) { Move(x, y); Thread.Sleep(80); mouse_event(2, 0, 0, 0, IntPtr.Zero); for (var i = 1; i <= 12; i++) { Move(x + (to - x) * i / 12, y); Thread.Sleep(15); } mouse_event(4, 0, 0, 0, IntPtr.Zero); }
  // トラックパッドの2本指スワイプの代わり。細かい横の動きを続けて送り、最後は勢いが弱まる形にする（向きは右が正）
  public static void Swipe(int way, int down) { foreach (var d in new[] { 6, 14, 24, 34, 38, 36, 30, 26, 22, 18, 15, 12, 10, 8, 6, 5, 4, 3, 2, 2, 1, 1 }) { if (down != 0) mouse_event(0x800, 0, 0, -d * down, IntPtr.Zero); if (way != 0) mouse_event(0x1000, 0, 0, d * way / (down == 0 ? 1 : 4), IntPtr.Zero); Thread.Sleep(14); } }
  public static void Wheel(int d) { mouse_event(0x800, 0, 0, d, IntPtr.Zero); }
  public static void Keys(params byte[] ks) { foreach (var k in ks) keybd_event(k, 0, 0, IntPtr.Zero); Array.Reverse(ks); foreach (var k in ks) keybd_event(k, 0, 2, IntPtr.Zero); }
  static Bitmap Grab() { var s = Screen; var w = Math.Min(s.Width, 1000); var b = new Bitmap(w, s.Height, PixelFormat.Format24bppRgb); using (var g = Graphics.FromImage(b)) g.CopyFromScreen(s.Right - w, 0, 0, 0, b.Size); return b; }
  public static void Shot(string path) { using (var b = Grab()) b.Save(path, ImageFormat.Png); }
  // 動きの途中を続けて写し、横に並べた1枚にする
  public static void Film(string path, int count, int every) {
    var list = new List<Bitmap>(); var times = new List<long>(); var w = Stopwatch.StartNew();
    for (var i = 0; i < count; i++) { while (w.ElapsedMilliseconds < i * every) Thread.Sleep(1); times.Add(w.ElapsedMilliseconds); list.Add(Grab()); }
    const int k = 2; int cw = list[0].Width / k, ch = list[0].Height / k, cols = 6, rows = (count + cols - 1) / cols;
    using (var sheet = new Bitmap(cw * cols, (ch + 16) * rows)) { using (var g = Graphics.FromImage(sheet)) { g.Clear(Color.White);
      for (var i = 0; i < count; i++) { int x = i % cols * cw, y = i / cols * (ch + 16); g.DrawString(times[i] + "ms", SystemFonts.DefaultFont, Brushes.Black, x, y); g.DrawImage(list[i], x, y + 16, cw, ch); } }
      sheet.Save(path, ImageFormat.Png); }
    foreach (var b in list) b.Dispose(); }
}
'@
[Look]::Prepare()
if ($Part -eq 'd') { Set-DisplayResolution -Width 1280 -Height 1024 -Force; Start-Sleep 3 } # タスクトレイの近くに出す時の高さは、背の高い画面でないと違いが出ない
$screen = [Look]::Screen
"画面 $screen" | Tee-Object "$Out\log.txt"

# 作り物の記録
$root = Join-Path $env:APPDATA 'HistoryRecorder'
New-Item -ItemType Directory -Force "$root\logs", "$root\img" | Out-Null
Add-Type -AssemblyName System.Drawing
foreach ($n in 1..3) {
  $b = New-Object Drawing.Bitmap 560, 360
  $g = [Drawing.Graphics]::FromImage($b); $g.Clear([Drawing.Color]::FromArgb(235, 238, 245))
  $f = New-Object Drawing.Font 'Segoe UI', 22
  $g.DrawString("Sample page $n", $f, [Drawing.Brushes]::Black, 170, 90)
  $g.FillRectangle([Drawing.Brushes]::SteelBlue, 200, 160, 160, 50)
  $g.DrawRectangle((New-Object Drawing.Pen ([Drawing.Color]::OrangeRed), 3), 198, 158, 164, 54)
  $b.Save("$root\img\s$n.png"); $g.Dispose(); $b.Dispose()
}
$day = (Get-Date).Date
$lines = New-Object Collections.Generic.List[string]
function Add-Event($time, $kind, $app, $title, $summary, $detail, $image) {
  $lines.Add((@{ Time = $time.ToString('yyyy-MM-ddTHH:mm:ss.fff'); Kind = $kind; AppName = $app; WindowTitle = $title; Summary = $summary; Detail = $detail; ImageFile = $image } | ConvertTo-Json -Compress))
}
# 前の時間帯（たくさん）と、見本の時間帯。日付をまたがないよう、0時台に置く
foreach ($i in 0..199) { Add-Event $day.AddMinutes(1).AddSeconds($i * 2) 3 'chrome' "ページ $($i % 5)" "「ボタン $i」をクリック" "ボタン $i" "s$(1 + $i % 3).png" }
Add-Event $day.AddMinutes(9) 1 'notepad' '' 'とても長い名前のファイルを写した時に、パネルが横へ滑らかに広がるかどうかを見るための、わざと長くした見本の文章です。' "1行目`n2行目`n3行目`n4行目`n5行目`n6行目`n7行目`n8行目`n9行目`n10行目" $null
Add-Event $day.AddMinutes(9).AddSeconds(5) 1 'notepad' '' '長い文' (((1..14) | % { "見本の $_ 行目です" }) -join "`n") $null
Add-Event $day.AddMinutes(8) 1 'word' '' 'パネルが横へ滑らかに広がるかどうかを見るための、わざと長くした見本の文章です。ここまで全部見えれば成功です。' '見本' $null
$t = $day.AddMinutes(30)
Add-Event $t.AddSeconds(61) 0 'Notion' '' '' '' $null
Add-Event $t.AddSeconds(80) 0 'Calendar' '12月' '' '' $null
Add-Event $t.AddSeconds(125) 3 'chrome' '天気' '「検索」をクリック' '検索' 's1.png'
Add-Event $t.AddSeconds(134) 3 'chrome' 'ニュース' '「次へ」をクリック' '次へ' 's2.png'
Add-Event $t.AddSeconds(192) 1 'chrome' 'ニュース' '見本の文章です' "見本の文章です`n2行目もあります" $null
Add-Event $t.AddSeconds(248) 6 'explorer' 'ドキュメント' 'ファイル：メモ.txt' 'C:\Users\sample\Documents\メモ.txt' $null
Add-Event $t.AddSeconds(260) 2 'explorer' 'ドキュメント' '貼り付け：見積書.pdf' 'C:\Users\sample\Documents\見積書.pdf' $null
Add-Event $t.AddSeconds(280) 3 'chrome' '天気' '「閉じる」をクリック' '閉じる' 's3.png'
Add-Event $t.AddSeconds(340) 7 'explorer' 'ドキュメント' 'ファイル：写真.png（デスクトップ → ドキュメント）' "写真.png`n`nどこから：explorer「デスクトップ」`nどこへ：explorer「ドキュメント」`n移した先：C:\Users\sample\Documents\写真.png" $null
[IO.File]::WriteAllLines("$root\logs\$($day.ToString('yyyy-MM-dd')).jsonl", $lines)

if ($Part -in 'docs', 'calendar') {
  # ドキュメントに載せる写真用。それらしい内容の作り物を、前の日までの5日分に置く
  $files = '見積書.pdf', '会議メモ.txt', '写真.png', '売上表.xlsx', '案内文.docx', '予定表.xlsx'
  $texts = '次の打ち合わせは金曜日の15時からです', 'ご確認をお願いします', 'https://example.com/guide', '合計 128,000円', '資料を共有フォルダーに置きました'
  $buttons = '検索', '次へ', '保存', '開く', '閉じる', '新しいタブ', '共有', '印刷'
  $pages = '天気予報', 'ニュース', '地図', '検索結果'
  $rand = New-Object Random 7
  foreach ($back in 1..5) {
    $d = $day.AddDays(-$back); $all = New-Object Collections.Generic.List[object]
    function Put($h, $m, $s, $k, $a, $w, $t, $x, $i) { $all.Add([pscustomobject]@{ T = $d.AddHours($h).AddMinutes($m).AddSeconds($s); K = $k; A = $a; W = $w; S = $t; D = $x; I = $i }) }
    foreach ($slot in 51..125) {
      if ($slot -in 72..77 -or ($back -eq 1 -and $slot -eq 86)) { continue }
      $n = [int]([Math]::Pow($rand.NextDouble(), 3) * 22 / [Math]::Sqrt($back)); if ($n -eq 0) { continue }
      foreach ($i in 1..$n) {
        $h = [Math]::Floor($slot / 6); $m = ($slot % 6) * 10 + $rand.Next(10); $sec = $rand.Next(60); $f = $files[$rand.Next(6)]; $x = $texts[$rand.Next(5)]; $b = $buttons[$rand.Next(8)]; $w = $pages[$rand.Next(4)]
        switch ($rand.Next(9)) {
          { $_ -le 3 } { Put $h $m $sec 3 'chrome' $w "「$b」をクリック" $b "s$(1 + $rand.Next(3)).png" }
          4 { Put $h $m $sec 1 'chrome' $w $x $x $null }
          5 { Put $h $m $sec 2 'notepad' '' $x $x $null }
          6 { Put $h $m $sec 6 'explorer' 'ドキュメント' "ファイル：$f" "C:\Users\sample\Documents\$f" $null }
          7 { Put $h $m $sec 7 'explorer' 'ドキュメント' "ファイル：$f（デスクトップ → ドキュメント）" "$f`n`nどこから：explorer「デスクトップ」`nどこへ：explorer「ドキュメント」`n移した先：C:\Users\sample\Documents\$f" $null }
          8 { Put $h $m $sec 0 'EXCEL' '売上表.xlsx' '' '' $null }
        }
      }
    }
    if ($back -eq 1) {
      Put 14 20 12 0 'EXCEL' '売上表.xlsx' '' '' $null
      Put 14 21 5 1 'EXCEL' '売上表.xlsx' '合計 128,000円' '合計 128,000円' $null
      Put 14 22 31 2 'notepad' '' '合計 128,000円' '合計 128,000円' $null
      Put 14 24 8 3 'chrome' '地図' '「検索」をクリック' '検索' 's1.png'
      Put 14 25 40 3 'chrome' '地図' '「共有」をクリック' '共有' 's2.png'
      Put 14 26 2 1 'chrome' '地図' 'https://example.com/map' 'https://example.com/map' $null
      Put 14 27 19 2 'notepad' '' 'https://example.com/map' 'https://example.com/map' $null
      Put 14 28 50 7 'explorer' 'ドキュメント' 'ファイル：写真.png（デスクトップ → ドキュメント）' "写真.png`n`nどこから：explorer「デスクトップ」`nどこへ：explorer「ドキュメント」`n移した先：C:\Users\sample\Documents\写真.png" $null
      Put 21 30 10 3 'chrome' '天気予報' '「検索」をクリック' '検索' 's1.png'
      Put 21 30 24 3 'chrome' '天気予報' '「次へ」をクリック' '次へ' 's2.png'
      Put 21 41 10 1 'chrome' 'ニュース' '次の打ち合わせは金曜日の15時からです' '次の打ち合わせは金曜日の15時からです' $null
      Put 21 42 33 2 'notepad' '' '次の打ち合わせは金曜日の15時からです' '次の打ち合わせは金曜日の15時からです' $null
      Put 21 47 5 7 'explorer' 'ドキュメント' 'ファイル：見積書.pdf（デスクトップ → ドキュメント）' "見積書.pdf`n`nどこから：explorer「デスクトップ」`nどこへ：explorer「ドキュメント」`n移した先：C:\Users\sample\Documents\見積書.pdf" $null
    }
    $lines.Clear(); foreach ($e in ($all | Sort-Object T)) { Add-Event $e.T $e.K $e.A $e.W $e.S $e.D $e.I }
    [IO.File]::WriteAllLines("$root\logs\$($d.ToString('yyyy-MM-dd')).jsonl", $lines)
  }
}
if ($Part -eq 'c') {
  # 日付がとても多い時の重さも見るため、もっと前の700日にも1件ずつ置く
  if ($Part -eq 'c') { foreach ($back in 40..739) { $lines.Clear(); $d = $day.AddDays(-$back); Add-Event $d.AddMinutes(600) 3 'chrome' '見本の窓 1' '「次へ」をクリック' '次へ' $null; [IO.File]::WriteAllLines("$root\logs\$($d.ToString('yyyy-MM-dd')).jsonl", $lines) } }
  # タイムライン用：前の日の8時〜22時に、量の違う記録を置く
  $rand = New-Object Random 5
  foreach ($back in 1, 2, 4, 5, 33) {
    $lines.Clear(); $d = $day.AddDays(-$back)
    Add-Event $d.AddMinutes(1325).AddSeconds(5) 7 'explorer' 'ドキュメント' 'ファイル：写真.png（デスクトップ → ドキュメント）' "写真.png`n`nどこから：explorer「デスクトップ」`nどこへ：explorer「ドキュメント」`n移した先：C:\Users\sample\Documents\写真.png" $null
    Add-Event $d.AddMinutes(1325).AddSeconds(9) 7 'explorer' 'ドキュメント' 'ファイル：とても長い名前の見積書.pdf（ドキュメント → notepad）' "とても長い名前の見積書.pdf`n`nどこから：explorer「ドキュメント」`nどこへ：notepad" $null
    $list = foreach ($s in 48..137) { $n = [int]([Math]::Pow($rand.NextDouble(), 3) * 40 / $back) + ($s % 3 -eq 0); if ($n -gt 0) { 1..$n | % { $d.AddMinutes($s * 10).AddSeconds($rand.Next(600)) } } }
    foreach ($t2 in ($list | Sort-Object)) {
      $k = (3, 3, 3, 1, 2, 6, 7, 0)[$rand.Next(8)]; $a = ('chrome', 'notepad', 'explorer')[$rand.Next(3)]
      Add-Event $t2 $k $a "見本の窓 $($rand.Next(4))" $(if ($k -eq 0) { '' } elseif ($k -eq 3) { '「次へ」をクリック' } else { 'とても長い見本の文章で、途中で省略される様子を見るためのもの' }) $(if ($k -eq 0) { '' } else { 'とても長い見本の文章で、途中で省略される様子を見るためのもの' }) $null
    }
    [IO.File]::WriteAllLines("$root\logs\$($d.ToString('yyyy-MM-dd')).jsonl", $lines)
    "$($d.ToString('M月d日')) $($lines.Count)件" | Tee-Object "$Out\log-c.txt" -Append
  }
}

function Set-Dark($on) {
  $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
  if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
  Set-ItemProperty $k AppsUseLightTheme ([int](-not $on)) -Type DWord
  [Look]::Told()
}
$right = $screen.Right; $x = $right - 12
function Panel-Open { [Look]::Keys(0x11, 0x12, 0x48) }

if ($Part -eq 'review') {
  # 40日前から使っている形にして、送り先は、この中だけの作り物の受け取り口にする。1回目は断り、2回目から受け取る
  $lines.Clear(); $first = $day.AddDays(-40); Add-Event $first.AddMinutes(600) 3 'chrome' '見本の窓' '「次へ」をクリック' '次へ' $null
  [IO.File]::WriteAllLines("$root\logs\$($first.ToString('yyyy-MM-dd')).jsonl", $lines)
  $env:HISTORY_RECORDER_REVIEW_URL = 'http://localhost:8765/send'
  $box = Start-Job -ArgumentList "$Out\received.txt" -ScriptBlock {
    param($file)
    $l = New-Object Net.HttpListener; $l.Prefixes.Add('http://localhost:8765/'); $l.Start(); $n = 0
    while ($true) {
      $c = $l.GetContext(); $text = '{"ok":true}'; if ($c.Request.Url.AbsolutePath -eq '/quit') { $c.Response.Close(); $l.Stop(); break }
      if ($c.Request.HttpMethod -eq 'POST') {
        $n++; $r = New-Object IO.StreamReader $c.Request.InputStream, ([Text.Encoding]::UTF8); [IO.File]::AppendAllText($file, $r.ReadToEnd() + "`n")
        if ($n -eq 1) { $text = '{"ok":false}' } else { $c.Response.Redirect('http://localhost:8765/echo'); $text = '' } # 本物と同じく、別の場所へ案内してから返事をする
      }
      $bytes = [Text.Encoding]::UTF8.GetBytes($text); $c.Response.OutputStream.Write($bytes, 0, $bytes.Length); $c.Response.Close()
    }
  }
}
Set-Dark $false
[Look]::Move(200, 400)
$app = Start-Process $Exe -PassThru
Start-Sleep 5
[Look]::Shot("$Out\01-first.png")
[Look]::Keys(0x1B); Start-Sleep 1
Panel-Open; [Look]::Film("$Out\02-slide-in.png", 18, 33); Start-Sleep 1
[Look]::Shot("$Out\03-light.png")
Set-Content "$Out\ready.txt" 'ok'

# 画面の部品は名前で探して押す（見た目の作りが変わっても動くように）
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
function Find-Part($name, $index = 0) {
  $c = New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $app.Id
  $wins = [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $c)
  $hit = @(); foreach ($w in $wins) { foreach ($e in $w.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) { if ($e.Current.Name -like $name -and -not $e.Current.IsOffscreen) { $hit += $e } } }
  if ($hit.Count -eq 0 -or $hit.Count -le $index) { "見つからない：$name" | Tee-Object "$Out\log.txt" -Append | Out-Host; return $null }
  ($hit[$index]).Current.BoundingRectangle
}
function Press($name, $index = 0) {
  $r = Find-Part $name $index
  if ($r) { [Look]::Click([int]($r.X + [Math]::Min(40, $r.Width / 2)), [int]($r.Y + $r.Height / 2)) }
}
if ($Part -eq 'd') {
# 表示位置：タスクトレイに変える、動かす、戻す
$area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$tall = [Math]::Min(720, $area.Height)
function Check($what, $ok, $more = '') { if (-not $ok) { $script:placeFailed++ }; "$(if ($ok) { 'OK' } else { 'NG' }) $what $more" | Tee-Object "$Out\log-d.txt" -Append | Out-Host }
# 縁のつまみは、窓の上下から32（影の余白12と、つまみの余白20）の所にある
function Is-At($what, $top) {
  $r = Find-Part 'パネルの幅'
  Check $what ($r -and [Math]::Abs($r.Top - 32 - $top) -le 4 -and [Math]::Abs($r.Bottom + 32 - $area.Bottom) -le 4) "$($r.Top)〜$($r.Bottom)（画面 $($area.Top)〜$($area.Bottom)）"
}
function Is-Closed($what) { Check $what ($null -eq (Find-Part 'パネルの幅')) }
Is-At '最初は画面の端' $area.Top
Press '設定'; Start-Sleep 1; [Look]::Shot("$Out\80-settings.png")
Press '表示位置'; Start-Sleep 1; [Look]::Shot("$Out\81-choices.png"); Press 'タスクトレイ'; [Look]::Film("$Out\82-moving.png", 18, 50); Start-Sleep 1; [Look]::Shot("$Out\83-tray-settings.png")
Is-At '変えると、タスクトレイの近くへ移る' ($area.Bottom - $tall)
Check '設定の画面のまま' ($null -ne (Find-Part '表示までの時間'))
Check '設定に保存される' ((Get-Content "$root\settings.json" -Raw) -match '"Position":\s*"Tray"')
Check '上の空いた所は、下のアプリを押せる' ([Look]::Owner($right - 200, $area.Bottom - $tall - 20) -ne $app.Id)
[Look]::Keys(0x1B); [Look]::Film("$Out\84-tray-out.png", 12, 40); Start-Sleep 1; Is-Closed 'Escで引っ込む'
Panel-Open; [Look]::Film("$Out\85-tray-in.png", 18, 33); Start-Sleep 1; [Look]::Shot("$Out\86-tray.png")
Is-At '開くキーでもタスクトレイの近く' ($area.Bottom - $tall)
$r = Find-Part 'パネルの幅'; [Look]::Drag([int]($r.X + 6), [int]($r.Y + $r.Height / 2), $right - 712); Start-Sleep 1; [Look]::Shot("$Out\87-tray-wide.png")
$wide = [int]($right - 12 - (Find-Part 'パネルの幅').X - 4); Check '幅も変えられる' ([Math]::Abs($wide - 700) -le 10) "$wide"
[Look]::Keys(0x1B); Start-Sleep 1
[Look]::Move(200, 400); Start-Sleep -m 400; [Look]::Move($screen.Right - 1, 400); Start-Sleep 3; [Look]::Shot("$Out\88-edge.png")
Is-At '端にマウスを当てた時は、画面の端から' $area.Top
[Look]::Move(100, 400); Start-Sleep 2; Is-Closed '離れたら引っ込む'
# 途中で何度も切り替えても、最後の形に落ち着くか
1..6 | % { Panel-Open; Start-Sleep -m 120 }; Start-Sleep 1; Is-Closed '続けて6回押すと、閉じている'
Panel-Open; Start-Sleep 1; Press '設定'; Start-Sleep 1; Press '表示位置'; Start-Sleep 1; Press '画面の端'; Start-Sleep 2; [Look]::Shot("$Out\89-back.png")
Is-At '戻すと、画面の端へ移る' $area.Top
# テーマ：Windows の設定と違う方を選んでも、その場で変わり、開き直しても残るか
function Is-Theme($what, $dark) {
  $r = Find-Part 'パネルの幅'; $b = New-Object Drawing.Bitmap 1, 1; $g = [Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen([int]($r.X + 16), 300, 0, 0, $b.Size); $c = $b.GetPixel(0, 0); $g.Dispose(); $b.Dispose()
  Check $what (($c.GetBrightness() -lt 0.3) -eq $dark) "$c"
}
function Choose-Theme($name, $dark) {
  Press 'テーマ'; Start-Sleep 1; [Look]::Shot("$Out\90-theme-$name.png"); Press $name; Start-Sleep 2; [Look]::Shot("$Out\91-theme-$name.png"); Is-Theme "$name を選ぶ" $dark
}
Set-Dark $false; Start-Sleep 1
Press '戻る'; Start-Sleep 1; Press '設定'; Start-Sleep 1
Is-Theme '最初は Windows に合わせて明るい' $false
Choose-Theme 'ダーク' $true
Check 'テーマが保存される' ((Get-Content "$root\settings.json" -Raw) -match '"Theme":\s*"Dark"')
foreach ($look in 'ツリー', 'タイムライン', 'カード') { if ($look -eq 'ツリー') { Press '戻る'; Start-Sleep 1 }; Press $look; Start-Sleep 1; [Look]::Shot("$Out\92-dark-$look.png") }
Stop-Process $app -Force; Start-Sleep 1; $app = Start-Process $Exe -PassThru; Start-Sleep 5
Is-Theme '起動し直してもダークのまま' $true
Set-Dark $true; Start-Sleep 1; Press '設定'; Start-Sleep 1
Choose-Theme 'ライト' $false
# ハイコントラスト：黒に近い灰色 #17191C（ダークは #1E1E1F なので、見分けられる）
function Is-Contrast($what, $black) {
  $r = Find-Part 'パネルの幅'; $b = New-Object Drawing.Bitmap 1, 1; $g = [Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen([int]($r.X + 16), 300, 0, 0, $b.Size); $c = $b.GetPixel(0, 0); $g.Dispose(); $b.Dispose()
  Check $what ((('{0:X2}{1:X2}{2:X2}' -f $c.R, $c.G, $c.B) -eq '17191C') -eq $black) "$c"
}
Choose-Theme 'ハイコントラスト' $true
Is-Contrast 'ハイコントラストは黒に近い灰色' $true
foreach ($look in 'ツリー', 'タイムライン', 'カード') { if ($look -eq 'ツリー') { Press '戻る'; Start-Sleep 1 }; Press $look; Start-Sleep 1; [Look]::Shot("$Out\93-contrast-$look.png") }
Press 'ピン留め'; Start-Sleep 1; Press 'アプリ：*'; Start-Sleep 1; [Look]::Shot("$Out\94-contrast-pin.png"); Press 'ピン留め'
Stop-Process $app -Force; Start-Sleep 1; $app = Start-Process $Exe -PassThru; Start-Sleep 5
Press '設定'; Start-Sleep 1
Is-Contrast '起動し直してもハイコントラストのまま' $true
Choose-Theme 'システムに合わせる' $true
Is-Contrast '戻すとダークの色になる' $false
Set-Dark $false; Start-Sleep 2; Is-Theme 'システムに合わせている時は、Windows と一緒に変わる' $false
} elseif ($Part -eq 'review') {
function Check($what, $ok) { if (-not $ok) { $script:reviewFailed++ }; "$(if ($ok) { 'OK' } else { 'NG' }) $what" | Tee-Object "$Out\log-review.txt" -Append | Out-Host }
function Has($name) { $null -ne (Find-Part $name) }
function Saved { Get-Content "$root\settings.json" -Raw }
function Again { Stop-Process $app -Force; Start-Sleep 1; $script:app = Start-Process $Exe -PassThru; Start-Sleep 5 }
Check '40日使うと案内が出る' (Has 'インストールから半月が経過しました')
Check '使い始めた日は、いちばん古い記録の日' ((Saved) -match "`"FirstUse`":\s*`"$($first.ToString('yyyy-MM-dd'))`"")
Press 'レビュー' 0; [Look]::Film("$Out\r1-open.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\r2-empty.png")
Check 'レビューの画面が開く' (Has '評価')
Press '送信'; Start-Sleep 1; [Look]::Shot("$Out\r3-unrated.png")
Check '評価がない時は送らずに知らせる' ((Has '*評価を選択してください。') -and -not (Test-Path "$Out\received.txt"))
Press '星4つ'; Start-Sleep -m 300; Check '選ぶと知らせが消える' (-not (Has '*評価を選択してください。'))
Press '要望'; Press '不具合'; Press '不具合'; Press '要望'
$r = Find-Part 'コメント（任意）' 1; if (-not $r) { $r = Find-Part 'コメント（任意）' }; [Look]::Click([int]($r.X + 100), [int]($r.Bottom - 20))
Set-Clipboard ('あ' * 201); [Look]::Keys(0x11, 0x56); Start-Sleep 1; [Look]::Shot("$Out\r4-long.png")
Check '200文字を超えると知らせる' ((Has '*200文字以内で入力してください。') -and (Has '201／200文字'))
[Look]::Keys(0x11, 0x41); Set-Clipboard "色ごとに絞り込みたい`r`n2行目"; [Look]::Keys(0x11, 0x56); Start-Sleep 1; [Look]::Keys(0x0D); [Look]::Keys(0x41); Start-Sleep 1
[Look]::Shot("$Out\r5-written.png"); Check '改行も1文字で数える' (Has '16／200文字')
[Look]::Move(100, 400); Start-Sleep 1
Press '送信'; Start-Sleep 2; [Look]::Shot("$Out\r6-refused.png")
Check '断られた時は、書いた物を残して知らせる' ((Has '*送信できませんでした。あとでやり直してください') -and (Has '16／200文字'))
Press '送信'; [Look]::Film("$Out\r7-sending.png", 12, 60); Start-Sleep 2; [Look]::Shot("$Out\r8-thanks.png")
Check 'お礼が出て、案内は消える' ((Has 'ご協力ありがとうございました*') -and -not (Has 'インストールから半月が経過しました'))
$sent = @(Get-Content "$Out\received.txt" -Encoding UTF8 | ConvertFrom-Json)
Check '届いた中身' ($sent.Count -eq 2 -and $sent[1].app -eq 'History Recorder' -and $sent[1].stars -eq 4 -and $sent[1].kind -eq '要望' -and $sent[1].message -match "^色ごとに絞り込みたい`n2行目`na$" -and $sent[1].months -eq 1 -and $sent[1].os -eq 'Windows' -and @($sent[1].PSObject.Properties).Count -eq 6)
Press 'レビュー'; Start-Sleep 1; Check '送った後は空に戻る' (Has '0／200文字'); Check 'お礼は開き直すと消える' (-not (Has 'ご協力ありがとうございました*'))
Press '戻る'; Start-Sleep 1; Press '設定'; Start-Sleep 1; Check '設定も開ける' ((Has 'テーマ') -and -not (Has '評価')); Press '戻る'; Start-Sleep 1
Again; Check '起動し直しても、案内はもう出ない' (-not (Has 'インストールから半月が経過しました'))
# 閉じた時
Stop-Process $app -Force; Start-Sleep 1; [IO.File]::WriteAllText("$root\settings.json", '{"Theme":"Contrast","FirstRunNoticeShown":true}'); $app = Start-Process $Exe -PassThru; Start-Sleep 5
[Look]::Shot("$Out\r9-contrast-notice.png"); Press 'レビュー'; Start-Sleep 1; Press '星5つ'; Press '感想'; Start-Sleep 1; [Look]::Shot("$Out\r10-contrast.png")
Press '戻る' 0; Start-Sleep 1; Check '戻っただけなら、案内は残る' (Has 'インストールから半月が経過しました')
Press '閉じる'; Start-Sleep 1; [Look]::Shot("$Out\r11-dismissed.png"); Check '閉じると、後から送る方法を伝える' ((Has '本案内は今回限り*') -and -not (Has 'インストールから半月が経過しました'))
Again; Check '閉じた後は、もう出ない' (-not (Has 'インストールから半月が経過しました')); Check 'レビューはいつでも開ける' (Has 'レビュー')
# 使い始めて13日
Stop-Process $app -Force; Start-Sleep 1; [IO.File]::WriteAllText("$root\settings.json", "{`"Theme`":`"Dark`",`"FirstRunNoticeShown`":true,`"FirstUse`":`"$($day.AddDays(-13).ToString('yyyy-MM-dd'))`"}"); $app = Start-Process $Exe -PassThru; Start-Sleep 5
Check '2週間たつまでは出ない' (-not (Has 'インストールから半月が経過しました')); Press 'レビュー'; Start-Sleep 1; Press '星3つ'; Start-Sleep 1; [Look]::Shot("$Out\r12-dark.png")
try { Invoke-WebRequest 'http://localhost:8765/quit' -UseBasicParsing | Out-Null } catch {} # 待っている途中は Stop-Job では止まらない
} elseif ($Part -eq 'a') {
Press 'explorer*'; Start-Sleep 1; Press 'explorer*'; [Look]::Film("$Out\04-open-branch.png", 12, 40); Start-Sleep 1
Press '*クリック 2件*'; Start-Sleep 1; [Look]::Shot("$Out\05-opened.png")
Press '画像を拡大'; [Look]::Film("$Out\06-zoom.png", 18, 33); Start-Sleep 1; [Look]::Shot("$Out\07-zoomed.png")
Press '画像を縮小'; [Look]::Film("$Out\08-unzoom.png", 12, 40); Start-Sleep 1
Press '*アプリ：すべて*'; Start-Sleep 1; [Look]::Shot("$Out\09-filter.png"); Press '*アプリ：すべて*'; Start-Sleep 1
Press '設定'; [Look]::Film("$Out\10-to-settings.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\11-settings.png")
[Look]::Move($right - 250, 500); 1..12 | % { [Look]::Wheel(-240); Start-Sleep -m 60 }; Start-Sleep 1; [Look]::Shot("$Out\12-settings-end.png")
Press '選択'; Start-Sleep 2; [Look]::Move($right - 250, 500); [Look]::Wheel(-600); Start-Sleep 1; [Look]::Shot("$Out\13-erase.png")
Set-Dark $true
[Look]::Keys(0x1B); [Look]::Film("$Out\14-slide-out.png", 12, 33); Start-Sleep 1
Panel-Open; Start-Sleep 2; [Look]::Shot("$Out\15-dark.png")
Press '設定'; Start-Sleep 1; [Look]::Shot("$Out\16-dark-settings.png"); Press '戻る'; Start-Sleep 1
[Look]::Keys(0x1B); Start-Sleep 1
[Look]::Move(200, 400); Start-Sleep -m 400; [Look]::Move($screen.Right - 1, 400); [Look]::Film("$Out\17-edge.png", 18, 60); Start-Sleep 1
[Look]::Move(100, 400); [Look]::Film("$Out\18-leave.png", 12, 60)
Panel-Open; Start-Sleep 1
# 途中で何度も切り替えても、最後の形に落ち着くか
1..5 | % { Panel-Open; Start-Sleep -m 120 }; Start-Sleep 1; [Look]::Shot("$Out\19-after-flips.png"); Panel-Open; Start-Sleep 1; [Look]::Shot("$Out\20-after-flips2.png")
} elseif ($Part -eq 'b') {
Press "$($day.ToString('yyyy/MM/dd')) 00:30*"; Start-Sleep 1
Press "$($day.ToString('yyyy/MM/dd')) 00:00*" ; [Look]::Film("$Out\30-open-many.png", 18, 33); Start-Sleep 1; [Look]::Shot("$Out\31-many.png")
"左の透明な所を押せる（False が正しい）：$([Look]::Owner(60, 600) -eq $app.Id)　パネルの上（True が正しい）：$([Look]::Owner($right - 200, 600) -eq $app.Id)" | Tee-Object "$Out\log-b.txt" -Append
Press '*コピー 2件*'; [Look]::Film("$Out\43-widen.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\44-widened.png"); Press '*コピー 2件*'; Start-Sleep 1
Press '*クリック 200件*'; Start-Sleep 1; [Look]::Shot("$Out\32-200.png")
[Look]::Move($right - 250, 500); [Look]::Film("$Out\33-scroll.png", 1, 1); 1..40 | % { [Look]::Wheel(-360); Start-Sleep -m 30 }; Start-Sleep 1; [Look]::Shot("$Out\34-scrolled.png")
1..60 | % { [Look]::Wheel(720); Start-Sleep -m 15 }; Start-Sleep 1; [Look]::Shot("$Out\35-top.png")
Press "$($day.ToString('yyyy/MM/dd')) 00:00*"; Start-Sleep 1; Press "$($day.ToString('yyyy/MM/dd')) 00:30*"; Start-Sleep 1
Press '前の日'; Start-Sleep 1; [Look]::Shot("$Out\36-empty-day.png"); Press '次の日'; Start-Sleep 1
Press 'ピン留め'; [Look]::Click(120, 740); [Look]::Film("$Out\37-live.png", 18, 90); Start-Sleep 1; [Look]::Shot("$Out\38-live.png")
Press '*日時：すべて*'; Start-Sleep 1; [Look]::Shot("$Out\39-time.png"); Press '*日時：すべて*'; Start-Sleep 1
Press '*操作：すべて*'; Start-Sleep 1; Press 'コピー'; Start-Sleep 1; [Look]::Shot("$Out\40-filtered.png"); Press '解除'; Start-Sleep 1; [Look]::Shot("$Out\41-cleared.png")
Press '記録中*'; Start-Sleep 1; [Look]::Shot("$Out\42-paused.png")
} elseif ($Part -eq 'calendar') {
$script:calFailed = 0
function Cal($what, $ok, $more = '') { if (-not $ok) { $script:calFailed++ }; "$(if ($ok) { 'OK' } else { 'NG' }) $what $more" | Tee-Object "$Out\log-calendar.txt" -Append | Out-Host }
function Saved-Height { (Get-Content "$root\settings.json" -Raw | ConvertFrom-Json).CalendarHeight }
function DragDown($x, $y, $to) { [Look]::Move($x, $y); Start-Sleep -m 80; [Look]::Hold($true); foreach ($i in 1..12) { [Look]::Move($x, [int]($y + ($to - $y) * $i / 12)); Start-Sleep -m 15 }; [Look]::Hold($false); Start-Sleep 1 }
function Chosen($d) { $null -ne (Find-Part "カレンダー $($d.ToString('M月d日'))、*選択中") }
Press 'カレンダー'; [Look]::Film("$Out\90-to-calendar.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\91-calendar.png")
Cal '今日が選ばれている' (Chosen $day)
$c = Find-Part "カレンダー $($day.ToString('M月d日'))、*"; Cal 'マスが横いっぱいに広がる' ($c.Width -ge 50 -and $c.Height -ge 30) "$($c.Width)x$($c.Height)"
# 行を押すと詳細が開き、もう一度押すと閉じる
Press '切り取り 00:*閉じています'; Start-Sleep 1; [Look]::Shot("$Out\92-open.png"); Cal '詳細が開く' ($null -ne (Find-Part '切り取り 00:*開いています'))
Press '切り取り 00:*開いています'; Start-Sleep 1; Cal '詳細が閉じる' ($null -ne (Find-Part '切り取り 00:*閉じています'))
# 高さ：下へ、上へ、行き過ぎ、ダブルクリック
function Handle-At { $r = Find-Part 'カレンダーの高さ'; [pscustomobject]@{ X = [int]($r.X + $r.Width / 2); Y = [int]($r.Y + 6) } }
$h0 = Handle-At; DragDown $h0.X $h0.Y ($h0.Y + 60); $h1 = Handle-At; [Look]::Shot("$Out\93-taller.png"); Cal '下へ60広げる' ([Math]::Abs($h1.Y - $h0.Y - 60) -le 2) "$($h1.Y - $h0.Y) 保存 $(Saved-Height)"
DragDown $h1.X $h1.Y ($h1.Y - 130); $h2 = Handle-At; [Look]::Shot("$Out\94-shorter.png"); Cal '上へ130縮める' ([Math]::Abs($h1.Y - $h2.Y - 130) -le 2) "$($h1.Y - $h2.Y) 保存 $(Saved-Height)"
DragDown $h2.X $h2.Y 60; Cal '狭くし過ぎても150で止まる' ((Saved-Height) -eq 150) "保存 $(Saved-Height)"; [Look]::Shot("$Out\95-lowest.png")
[Look]::Keys(0x1B); Start-Sleep 1; Panel-Open; Start-Sleep 2; $low = Handle-At; Cal '開き直しても同じ高さ' ([Math]::Abs($h0.Y - $low.Y - 140) -le 2) "$($h0.Y - $low.Y)"
DragDown $low.X $low.Y ($screen.Height - 5); $big = Handle-At; [Look]::Shot("$Out\96-tallest.png"); Cal '広げ過ぎても記録が残る' ($big.Y -lt $screen.Height - 100) "$($screen.Height - $big.Y)"
[Look]::Click($big.X, $big.Y); [Look]::Click($big.X, $big.Y); Start-Sleep 1; $back = Handle-At; Cal 'ダブルクリックで戻る' ([Math]::Abs($back.Y - $h0.Y) -le 2 -and (Saved-Height) -eq 0) "$($back.Y - $h0.Y)"
# 日付と月
1..3 | % { Press '前の日'; Start-Sleep 1 }; Cal '上の矢印で日付を変えると、その日が出る' (Chosen $day.AddDays(-3)); [Look]::Shot("$Out\97-past.png")
Press '今日'; Start-Sleep 1; Cal '今日へ戻る' (Chosen $day)
$other = $day.AddDays(-1); if ($other.Month -ne $day.Month) { Press '前の月'; Start-Sleep 1 }
Press "カレンダー $($other.ToString('M月d日'))、*"; Start-Sleep 1; Cal 'カレンダーで日付を選ぶ' ($null -ne (Find-Part $other.ToString('yyyy/MM/dd'))); [Look]::Shot("$Out\98-day.png")
[Look]::Move($right - 250, [int]($h0.Y + 120)); 1..60 | % { [Look]::Wheel(-600); Start-Sleep -m 30 }; Start-Sleep 1; [Look]::Shot("$Out\98b-scrolled.png")
Press '今日'; Start-Sleep 1
if ($day.Day -le 5) { Press '前の月'; [Look]::Film("$Out\99-month.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\99b-month.png"); Cal '前の月が出る' ($null -ne (Find-Part "カレンダー $($day.AddMonths(-1).Month)月1日、*")); Press '今日'; Start-Sleep 1 }
Press '*操作：すべて*'; Start-Sleep 1; Press 'コピー'; Start-Sleep 1; [Look]::Shot("$Out\100-filtered.png"); Press '解除'; Start-Sleep 1; Press '*操作：すべて*'; Start-Sleep 1
Set-Dark $true; Start-Sleep 1; [Look]::Shot("$Out\101-dark.png")
Press 'ツリー'; Start-Sleep 1; [Look]::Shot("$Out\102-tree.png")
} elseif ($Part -eq 'docs') {
$name = "$($day.AddDays(-1).ToString('M月d日'))、*"
Press 'タイムライン'; Start-Sleep 1; Press $name; Start-Sleep 1
$g = Find-Part '時刻ごとの記録*'
$last = [Math]::Max(21, (Get-Date).Hour); $at = ($last * 6 + 5 - 86 + 0.5) / (($last + 1) * 6)
[Look]::Move([int]($g.Right - 5), [int]($g.Y + $g.Height * $at)); Start-Sleep 1; [Look]::Shot("$Out\docs-timeline.png")
[Look]::Move(200, 400); Press 'カード'; Start-Sleep 1; Press $name; Start-Sleep 1; [Look]::Move(200, 400); Start-Sleep 1; [Look]::Shot("$Out\docs-cards.png")
} else {
Press 'タイムライン'; [Look]::Film("$Out\50-to-timeline.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\51-today.png")
$name = "$($day.AddDays(-1).ToString('M月d日'))、*"
Press $name; [Look]::Film("$Out\52-day.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\53-day.png")
$g = Find-Part '時刻ごとの記録*'
"棒の場所 $g" | Tee-Object "$Out\log-c.txt" -Append
foreach ($at in 0.04, 0.15, 0.34, 0.6) { [Look]::Move([int]($g.Right - 5), [int]($g.Y + $g.Height * $at)); Start-Sleep -m 500; [Look]::Shot("$Out\54-hover-$at.png"); if (Find-Part '時刻ごとの記録 *件') { "なぞった：$at" | Tee-Object "$Out\log-c.txt" -Append } }
# 上から順に動かして、記録のある棒を探して押す
foreach ($at in 0.13, 0.137, 0.144, 0.15, 0.157, 0.164) { [Look]::Click([int]($g.Right - 5), [int]($g.Y + $g.Height * $at)); Start-Sleep -m 300; if (Find-Part '閉じる') { break } }
[Look]::Move(200, 400); Start-Sleep 1; [Look]::Shot("$Out\55-pinned.png")
[Look]::Keys(0x1B); Start-Sleep 1; [Look]::Shot("$Out\56-esc.png")
[Look]::Click([int]($g.Right - 5), [int]($g.Y + $g.Height * $at)); Start-Sleep 1
Press 'ツリーで表示'; Start-Sleep 1; [Look]::Shot("$Out\57-tree.png")
Press 'すべて表示'; Start-Sleep 1; [Look]::Shot("$Out\57b-all.png")
Press 'タイムライン'; Start-Sleep 1
Press '*操作：すべて*'; Start-Sleep 1; Press 'コピー'; Start-Sleep 1; [Look]::Shot("$Out\58-filtered.png"); Press '解除'; Start-Sleep 1; Press '*操作：すべて*'; Start-Sleep 1
Set-Dark $true; Start-Sleep 1; [Look]::Move([int]($g.Right - 5), [int]($g.Y + $g.Height * $at)); Start-Sleep 1; [Look]::Shot("$Out\59-dark.png")
[Look]::Keys(0x1B); Start-Sleep 1; Panel-Open; Start-Sleep 2; [Look]::Shot("$Out\60-reopen.png")
[Look]::Move($right - 420, 600); 1..12 | % { [Look]::Wheel(-600); Start-Sleep -m 40 }; Start-Sleep 1; [Look]::Shot("$Out\61-days-scrolled.png")
# 縁をドラッグして幅を変え、開き直しても同じ幅か、ダブルクリックで戻るか
function Wide { $r = Find-Part 'パネルの幅'; [int]($right - 12 - $r.X - 4) }
"最初の幅 $(Wide)" | Tee-Object "$Out\log-c.txt" -Append
$r = Find-Part 'パネルの幅'; [Look]::Drag([int]($r.X + 6), 400, $right - 812); Start-Sleep 1; [Look]::Shot("$Out\62-wide.png")
"800にした幅 $(Wide)" | Tee-Object "$Out\log-c.txt" -Append
Press 'ツリー'; Start-Sleep 1; [Look]::Shot("$Out\63-wide-tree.png")
[Look]::Keys(0x1B); Start-Sleep 1; Panel-Open; Start-Sleep 2
"開き直した幅 $(Wide)" | Tee-Object "$Out\log-c.txt" -Append
$r = Find-Part 'パネルの幅'; [Look]::Drag([int]($r.X + 6), 400, $right - 100); Start-Sleep 1
"狭くし過ぎた時 $(Wide)" | Tee-Object "$Out\log-c.txt" -Append
$r = Find-Part 'パネルの幅'; [Look]::Drag([int]($r.X + 6), 400, $right - 712); Start-Sleep 1
"700にした幅 $(Wide)" | Tee-Object "$Out\log-c.txt" -Append
$r = Find-Part 'パネルの幅'; [Look]::Click([int]($r.X + 6), 400); [Look]::Click([int]($r.X + 6), 400); Start-Sleep 1
"ダブルクリックの後 $(Wide)" | Tee-Object "$Out\log-c.txt" -Append
# 日付の一覧とグラフの間
Set-Dark $false; Press '*操作：すべて*'; Start-Sleep 1; Press 'タイムライン'; Start-Sleep 1
function Split { [int]((Find-Part '日付の一覧の幅').X + 6 - (Find-Part 'パネルの幅').X) }
"一覧の幅 $(Split)" | Tee-Object "$Out\log-c.txt" -Append
$r = Find-Part '日付の一覧の幅'; [Look]::Drag([int]($r.X + 6), 400, [int]($r.X + 56)); Start-Sleep 1; [Look]::Shot("$Out\64-split.png")
"50広げた後 $(Split)" | Tee-Object "$Out\log-c.txt" -Append
$r = Find-Part '日付の一覧の幅'; [Look]::Click([int]($r.X + 6), 400); [Look]::Click([int]($r.X + 6), 400); Start-Sleep 1
"ダブルクリックの後 $(Split)" | Tee-Object "$Out\log-c.txt" -Append
# カード
Press 'ツリー'; Start-Sleep 1; Press 'カード'; [Look]::Film("$Out\70-to-cards.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\71-cards.png")
Press 'クリック 00:*閉じています'; [Look]::Film("$Out\73-open-card.png", 12, 40); Start-Sleep 1; [Look]::Shot("$Out\74-opened-card.png")
# カードの一番下の隅を押しても、開閉するか
$c = Find-Part 'クリック 00:*開いています'; $script:cardFailed = 1
if ($c) { [Look]::Click([int]($c.X + 6), [int]($c.Bottom - 5)); Start-Sleep 1; [Look]::Shot("$Out\74b-corner.png"); $d = Find-Part 'クリック 00:*閉じています'; if ($d -and [Math]::Abs($d.Y - $c.Y) -lt 3) { $script:cardFailed = 0 } }
"$(if ($script:cardFailed) { 'NG' } else { 'OK' }) カードの隅を押して閉じる（$c → $d）" | Tee-Object "$Out\log-c.txt" -Append | Out-Host
Press $name; Start-Sleep 1; [Look]::Shot("$Out\72-cards-day.png")
[Look]::Move($right - 250, 500); 1..40 | % { [Look]::Wheel(-600); Start-Sleep -m 40 }; Start-Sleep 1; [Look]::Shot("$Out\75-cards-scrolled.png"); $all = Find-Part '*貼り付け 2*'; if ($all) { Press '*→ 貼り付け 2*閉じています'; Start-Sleep 1; [Look]::Shot("$Out\75b-carried.png") }
$r = Find-Part $name; [Look]::Move($right - 250, [int]($r.Y + 20)); 1..60 | % { [Look]::Wheel(-240); Start-Sleep -m 40 }; Start-Sleep 1; [Look]::Shot("$Out\76-tabs-scrolled.png")
# カードの上の左右スワイプで、1日ずつ動くか。縦に送っている時は動かないか
Press $name; Start-Sleep 1; [Look]::Move($right - 250, 500); Start-Sleep -m 400
$script:swipeFailed = 0
function Day-Is($back, $what) { $d = $day.AddDays(-$back).ToString('yyyy/MM/dd'); $ok = $null -ne (Find-Part $d); if (-not $ok) { $script:swipeFailed++ }; "$(if ($ok) { 'OK' } else { 'NG' }) スワイプ $what → $d" | Tee-Object "$Out\log-c.txt" -Append | Out-Host }
Day-Is 1 '始め'
[Look]::Swipe(1, 0); [Look]::Shot("$Out\79-swiping.png"); Start-Sleep 1; Day-Is 2 '左へ1回（前の日）'
[Look]::Swipe(-1, 0); Start-Sleep 1; Day-Is 1 '右へ1回（新しい日）'
[Look]::Swipe(1, 0); [Look]::Swipe(1, 0); Start-Sleep 1; Day-Is 4 '左へ間を空けずに2回'
[Look]::Swipe(1, 1); Start-Sleep 1; Day-Is 4 '下へ送りながら少し横'
[Look]::Swipe(-1, 0); [Look]::Swipe(1, 0); Start-Sleep 1; Day-Is 4 '右へ送ってすぐ左へ'
1..4 | % { [Look]::Swipe(-1, 0); Start-Sleep -m 700 }; Day-Is 0 '右へ4回（今日で止まる）'
$r = Find-Part 'パネルの幅'; [Look]::Drag([int]($r.X + 6), 400, $right - 962); Start-Sleep 1; Set-Dark $true; Start-Sleep 1; [Look]::Shot("$Out\77-cards-wide-dark.png")
[Look]::Keys(0x1B); Start-Sleep 1; Panel-Open; Start-Sleep 2; [Look]::Shot("$Out\78-cards-reopen.png")
}
"生きている：$(-not $app.HasExited)　メモリ：$([int]((Get-Process -Id $app.Id).WorkingSet64 / 1MB))MB" | Tee-Object "$Out\log.txt" -Append
if ($app.HasExited) { throw '途中で落ちた' }
if ($script:reviewFailed) { throw 'レビューの確認に失敗' }
if ($script:placeFailed) { throw '表示位置の確認に失敗' }
if ($script:swipeFailed) { throw 'スワイプの確認に失敗' }
if ($script:calFailed) { throw 'カレンダーの確認に失敗' }
if ($script:cardFailed) { throw 'カードの開閉の確認に失敗' }
Stop-Process -Id $app.Id
