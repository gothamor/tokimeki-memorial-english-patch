# Watch whether candidate "unused" functions ever run during a forced game mode.
#
#   powershell.exe -File tools\emu\deadcode_run.ps1 -Name date -Tool "tools/emu/force_date.py 0 12 4 30"
#       [-Presses 40] [-Wait 4500] [-First "C,wait:12000,C,wait:12000,C,wait:9000"] [-Seconds 420]
#
# Launches the unpatched Sunday state, runs -Tool (it must detach on its own,
# as force_date/force_festival/force_trip do once their record is written),
# presses -First, then arms tools/emu/watch_exec.py on the candidates
# (game-internals §6f, "Other unreferenced functions") and presses C -Presses
# times. The watcher's log is .emu\census\dead_<Name>.txt; "done: 0 hit(s)"
# means none ran. Breakpoints slow the game, hence the long waits.
param([Parameter(Mandatory)][string]$Name, [string]$Tool = "", [int]$Presses = 40, [int]$Wait = 4500,
      [string]$First = "C,wait:12000", [int]$Seconds = 420,
      [string]$State = ".emu\savestates_backup\shiori_0423_unpatched.sav", [string]$Build = "orig",
      [string]$Addrs = "0x80049140 0x80054C74 0x8008EFE4 0x8008D8A0 0x8005A410 0x8008F934 0x80058DA0")
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
& "$here\launch_state.ps1" -State $State -Build $Build | Out-Null
$proc = $null
if ($Tool) {
    $a = $Tool.Split(" ", [StringSplitOptions]::RemoveEmptyEntries) + @("--timeout", "120")
    $proc = Start-Process python -ArgumentList $a -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput ".emu\census\dead_$Name.tool.log" -RedirectStandardError ".emu\census\dead_$Name.tool.err"
    Start-Sleep -Seconds 3
}
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$here\drive.ps1" -Seq $First | Out-Null
if ($proc) { $proc.WaitForExit(60000) | Out-Null; if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force } }
$w = @("$here\watch_exec.py", "$Seconds") + $Addrs.Split(" ", [StringSplitOptions]::RemoveEmptyEntries)
$watch = Start-Process python -ArgumentList $w -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput ".emu\census\dead_$Name.txt" -RedirectStandardError ".emu\census\dead_$Name.err"
Start-Sleep -Seconds 4
$seq = ""
for ($i = 1; $i -le $Presses; $i++) { $seq += "C,wait:$Wait,"; if ($i % 10 -eq 0) { $seq += "shot:dead_${Name}_$i," } }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$here\drive.ps1" -Seq ($seq + "shot:dead_${Name}_end") | Out-Null
$watch.WaitForExit(($Seconds + 30) * 1000) | Out-Null
Get-Content ".emu\census\dead_$Name.txt", ".emu\census\dead_$Name.err" -ErrorAction SilentlyContinue
