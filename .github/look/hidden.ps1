# 除外したアプリやパスワード管理アプリが、クリックの画像に写らないかを確かめる（作り物のアプリだけを使う）
param([string]$Exe, [string]$Out)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices; using System.Threading;
public static class T {
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, uint x, uint y, int d, IntPtr e);
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
  public static void Prepare() { SetProcessDPIAware(); }
  public static void Click(int x, int y) { var s = System.Windows.Forms.Screen.PrimaryScreen.Bounds; mouse_event(0x8001, (uint)(x * 65536.0 / s.Width) + 8, (uint)(y * 65536.0 / s.Height) + 8, 0, IntPtr.Zero); Thread.Sleep(80); mouse_event(2, 0, 0, 0, IntPtr.Zero); Thread.Sleep(40); mouse_event(4, 0, 0, 0, IntPtr.Zero); }
  public static void Keys(params byte[] ks) { foreach (var k in ks) keybd_event(k, 0, 0, IntPtr.Zero); Array.Reverse(ks); foreach (var k in ks) keybd_event(k, 0, 2, IntPtr.Zero); }
  // 秘密の色（赤紫。半分透けた物が重なって薄くなった色も含む）・塗りつぶし・白の点の数
  public static int[] Count(string path) { var n = new int[3]; using (var b = new Bitmap(path)) for (var y = 0; y < b.Height; y++) for (var x = 0; x < b.Width; x++) { var c = b.GetPixel(x, y);
    if (c.R - c.G > 60 && c.B - c.G > 60) n[0]++; else if (c.R == 128 && c.G == 128 && c.B == 128) n[1]++; else if (c.R > 250 && c.G > 250 && c.B > 250) n[2]++; } return n; }
}
'@
[T]::Prepare()
# 作り物のアプリ。色・場所・種類を指定して出す
$source = @'
using System; using System.Drawing; using System.Windows.Forms;
class Win : Form {
  bool glass; public Win(string[] a) { glass = a[5] == "glass"; Text = "sample"; StartPosition = FormStartPosition.Manual; Bounds = new Rectangle(int.Parse(a[1]), int.Parse(a[2]), int.Parse(a[3]), int.Parse(a[4])); BackColor = ColorTranslator.FromHtml(a[0]);
    TopMost = a[5] != "low"; if (glass) { FormBorderStyle = FormBorderStyle.None; Opacity = 0.5; } if (a[5] == "main" || a[5] == "low") Controls.Add(new Button { Text = "", Left = 20, Top = 100, Width = 120, Height = 40, BackColor = Color.White }); }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; if (glass) p.ExStyle |= 0x20; return p; } }
  [STAThread] static void Main(string[] a) { Application.Run(new Win(a)); }
}
'@
$dir = "$env:RUNNER_TEMP\apps"; New-Item -ItemType Directory -Force $dir | Out-Null
Add-Type -TypeDefinition $source -ReferencedAssemblies System.Drawing, System.Windows.Forms -OutputAssembly "$dir\OpenApp.exe" -OutputType WindowsApplication
foreach ($n in 'SecretApp', 'SampleKeePass', 'GlassApp') { Copy-Item "$dir\OpenApp.exe" "$dir\$n.exe" }

$root = Join-Path $env:APPDATA 'HistoryRecorder'
New-Item -ItemType Directory -Force "$root\logs", "$root\img" | Out-Null
$failed = 0
function Say($t) { $t | Tee-Object "$Out\log.txt" -Append | Out-Host }
function Start-App($excluded) {
  [IO.File]::WriteAllText("$root\settings.json", "{`"FirstRunNoticeShown`":true,`"AutoUpdateCheck`":false,`"EdgeShow`":false,`"ExcludedApps`":[$excluded]}")
  $script:app = Start-Process $Exe -PassThru; Start-Sleep 5
}
# windows：手前にする物を後に書く。OpenApp の OK を押して、残った画像の色を数える
function Try-Case($name, $windows, $check, [switch]$Panel) {
  $running = foreach ($w in $windows) { Start-Process "$dir\$($w[0]).exe" -ArgumentList $w[1] -PassThru; Start-Sleep -m 900 }
  if ($Panel) { [T]::Keys(0x11, 0x12, 0x48); Start-Sleep 2; Pin-Panel; Start-Sleep 1 }
  # 除外したアプリが前面にある時のクリックは元々残らないので、先に1回押して OpenApp を前面にする
  [T]::Click(380, 350); Start-Sleep 2
  $before = @(Get-ChildItem "$root\img" -Filter click-*.png).Count
  [T]::Click(380, 350); Start-Sleep 2
  $shot = Get-ChildItem "$root\img" -Filter click-*.png | Sort-Object LastWriteTime | Select-Object -Last 1
  if (@(Get-ChildItem "$root\img" -Filter click-*.png).Count -le $before) { Say "NG $name：画像が残らなかった"; $script:failed++ }
  else {
    Copy-Item $shot.FullName "$Out\$name.png"; $n = [T]::Count($shot.FullName)
    $ok = & $check $n[0] $n[1] $n[2]
    Say "$(if ($ok) { 'OK' } else { $script:failed++; 'NG' }) $name：秘密の色 $($n[0])　塗りつぶし $($n[1])　白 $($n[2])"
  }
  if ($Panel) { [T]::Keys(0x1B); Start-Sleep 1 }
  $running | Stop-Process -Force; Start-Sleep -m 500
}
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
function Pin-Panel {
  $c = New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::ProcessIdProperty), $app.Id
  foreach ($w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $c)) { foreach ($e in $w.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) {
    if ($e.Current.Name -eq 'ピン留め' -and -not $e.Current.IsOffscreen) { $r = $e.Current.BoundingRectangle; [T]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); return } } }
  Say 'ピン留めが見つからない'
}
$main = 'OpenApp', '#FFFFFF 300 200 300 300 main'
$low = 'OpenApp', '#FFFFFF 300 200 300 300 low' # 押しても、ほかの物の後ろのまま
Start-App ''
Try-Case '1-除外なし' @(@('SecretApp', '#FF00FF 560 200 300 300 top'), $main) { param($s, $g, $w) $s -gt 5000 -and $g -eq 0 }
Try-Case '2-パスワード管理' @($low, @('SampleKeePass', '#FF00FF 480 220 300 300 top')) { param($s, $g, $w) $s -eq 0 -and $g -gt 45000 -and $w -gt 5000 }
Stop-Process -Id $app.Id; Start-Sleep 1
Start-App '"SecretApp"'
Try-Case '3-隣' @(@('SecretApp', '#FF00FF 560 200 300 300 top'), $main) { param($s, $g, $w) $s -eq 0 -and $g -gt 5000 -and $w -gt 5000 }
Try-Case '4-手前に重なる' @($low, @('SecretApp', '#FF00FF 480 220 300 300 top')) { param($s, $g, $w) $s -eq 0 -and $g -gt 45000 -and $w -gt 5000 }
Try-Case '5-完全に後ろ' @(@('SecretApp', '#FF00FF 340 230 200 200 top'), $main) { param($s, $g, $w) $s -eq 0 -and $g -lt 20 -and $w -gt 20000 }
Try-Case '6-透けた物の後ろ' @($low, @('SecretApp', '#FF00FF 480 220 300 300 top'), @('GlassApp', '#FFFFFF 470 210 320 320 glass')) { param($s, $g, $w) $s -eq 0 -and $g -gt 45000 }
Try-Case '7-パネルの近く' @(,$main) { param($s, $g, $w) $s -eq 0 -and $g -gt 5000 -and $w -gt 20000 } -Panel
Say "生きている：$(-not $app.HasExited)　失敗：$failed"
if ($app.HasExited) { $failed++ } else { Stop-Process -Id $app.Id }
Set-Content "$Out\ready.txt" 'ok'
if ($failed) { throw "写り込みの確認に $failed 件失敗" }
