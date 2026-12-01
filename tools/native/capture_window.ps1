# Saves a picture of the running native port's window (tkn play), and
# optionally sends it keys first. Only that window is captured (PrintWindow),
# never the screen. Screenshots are game data: keep them out of the repo.
#
#   powershell.exe -File tools/native/capture_window.ps1 -Out shot.png [-Keys "0x0D,0x43"] [-KeyMs 120] [-ProcessId N]
#
# -Keys: virtual-key codes pressed in turn (held -KeyMs each), e.g. 0x0D
# Enter (Start), 0x43 C (Circle), 0x58 X (Cross), 0x26/0x28 Up/Down.
# -ProcessId: only that process's window (another session, or the launcher,
# may have a game window open too); without it, the first one found.
param([string]$Out, [string]$Keys = "", [int]$KeyMs = 120, [int]$ProcessId = 0)
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class NW {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string c, string t);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
}
"@
[NW]::SetProcessDPIAware() | Out-Null
$h = [IntPtr]::Zero
do {
  $h = [NW]::FindWindowEx([IntPtr]::Zero, $h, "TokimekiNativeWindow", [NullString]::Value)
  $owner = [uint32]0
  if ($h -ne [IntPtr]::Zero) { [NW]::GetWindowThreadProcessId($h, [ref]$owner) | Out-Null }
} while ($h -ne [IntPtr]::Zero -and $ProcessId -ne 0 -and $owner -ne $ProcessId)
if ($h -eq [IntPtr]::Zero) { "no native window"; exit 1 }
foreach ($k in ($Keys -split ',' | Where-Object { $_ })) {
  $vk = [IntPtr]([Convert]::ToInt32($k, 16))
  [NW]::PostMessage($h, 0x100, $vk, [IntPtr]1) | Out-Null
  Start-Sleep -Milliseconds $KeyMs
  [NW]::PostMessage($h, 0x101, $vk, [IntPtr]0xC0000001) | Out-Null
  Start-Sleep -Milliseconds 250
}
$r = New-Object NW+RECT
[NW]::GetClientRect($h, [ref]$r) | Out-Null
$bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[NW]::PrintWindow($h, $hdc, 3) | Out-Null   # PW_CLIENTONLY | PW_RENDERFULLCONTENT
$g.ReleaseHdc($hdc)
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
"saved $Out ($($bmp.Width)x$($bmp.Height))"
