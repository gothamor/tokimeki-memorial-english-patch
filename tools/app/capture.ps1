# Launches the native app (app/build/TokimekiPatcher.exe), optionally sends it
# input, and saves a picture of ITS OWN window (PrintWindow), never of the
# screen: other windows may be on top. See docs/native-app.md, "Testing".
#
#   powershell.exe -File tools/app/capture.ps1 -Exe app/build/TokimekiPatcher.exe -Out shot.png `
#       [-Arg "game.cue"] [-WaitMs 1500] [-Clicks "m:600,400;626,568;k:0x09"] [-Keep]
#
# -Clicks: "x,y" clicks, "m:x,y" only hovers, "k:0x09" presses a virtual key
# (client pixels). A click really clicks: don't click "Make the English copy"
# unless the output folder is a scratch folder.
param([string]$Exe, [string]$Out, [string]$Arg = "", [int]$WaitMs = 1500, [string]$Clicks = "", [switch]$Keep)
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class W {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int s);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
"@
[W]::SetProcessDPIAware() | Out-Null
$sw = [Diagnostics.Stopwatch]::StartNew()
$p = if ($Arg) { Start-Process -FilePath $Exe -ArgumentList $Arg -PassThru } else { Start-Process -FilePath $Exe -PassThru }
$h = [IntPtr]::Zero
while ($h -eq [IntPtr]::Zero -and $sw.ElapsedMilliseconds -lt 5000) { $h = [W]::FindWindow("TokimekiPatcherWindow", [NullString]::Value); Start-Sleep -Milliseconds 5 }
"window found after $($sw.ElapsedMilliseconds) ms"
[W]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds $WaitMs
# Actions, separated by ';': "x,y" clicks, "m:x,y" only moves the mouse (hover),
# "k:0x09" presses a virtual key.
foreach ($c in ($Clicks -split ';' | Where-Object { $_ })) {
  if ($c.StartsWith("k:")) {
    $vk = [IntPtr]([Convert]::ToInt32($c.Substring(2), 16))
    [W]::PostMessage($h, 0x100, $vk, [IntPtr]1) | Out-Null; Start-Sleep -Milliseconds 400
    continue
  }
  $move = $c.StartsWith("m:"); if ($move) { $c = $c.Substring(2) }
  $xy = $c -split ','; $l = [IntPtr](([int]$xy[1] -shl 16) -bor [int]$xy[0])
  [W]::PostMessage($h, 0x200, [IntPtr]0, $l) | Out-Null; Start-Sleep -Milliseconds 400
  if ($move) { continue }
  [W]::PostMessage($h, 0x201, [IntPtr]1, $l) | Out-Null; Start-Sleep -Milliseconds 60
  [W]::PostMessage($h, 0x202, [IntPtr]0, $l) | Out-Null; Start-Sleep -Milliseconds 700
}
# Capture only this window's own pixels (PrintWindow with PW_RENDERFULLCONTENT),
# never the screen: other windows may be on top of it.
$r = New-Object W+RECT
[W]::GetWindowRect($h, [ref]$r) | Out-Null
$w = $r.R - $r.L; $hh = $r.B - $r.T
$bmp = New-Object Drawing.Bitmap $w, $hh
$g = [Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[W]::PrintWindow($h, $hdc, 2) | Out-Null
$g.ReleaseHdc($hdc)
$bmp.Save($Out)
"captured $w x $hh"
if (-not $Keep) { [W]::PostMessage($h, 0x10, [IntPtr]0, [IntPtr]0) | Out-Null; Start-Sleep -Milliseconds 500; if (!$p.HasExited) { $p.Kill() } }
"cpu seconds: $($p.TotalProcessorTime.TotalSeconds)"
