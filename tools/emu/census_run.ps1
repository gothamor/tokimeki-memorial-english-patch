# One RAM-census run: launch a state, canary the candidate regions, play a
# game mode, then dump RAM and check which canaries were written.
#
#   powershell.exe -File tools\emu\census_run.ps1 -Name date [-Tool "tools/emu/force_date.py 0 1 4 30"]
#       [-Seq "C,wait:12000,..."] [-State .emu\savestates_backup\shiori_0423_unpatched.sav] [-Build orig]
#       [-Hidden]
#
# Writes .emu\census\<Name>.bin (RAM after the run) and .emu\census\<Name>.txt
# (the check). -Tool is started detached with --timeout 600, as the *_run.ps1
# scripts do, and stopped before the check (a forcer holds the GDB stub).
# Ranges: docs/game-internals.md "RAM map". Test cards only.
param([Parameter(Mandatory)][string]$Name, [string]$Tool = "", [string]$Seq = "wait:1000",
      [string]$State = ".emu\savestates_backup\shiori_0423_unpatched.sav", [string]$Build = "orig",
      [switch]$Hidden, [string]$Ranges = "")
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $Ranges) {
    $Ranges = "0x800E3800 0x800E5B00 0x800EA400 0x800F3400 0x800F4400 0x800FD400 " +
              "0x80100800 0x8010E000 0x80111400 0x8011EC00 0x80126000 0x80128A00 " +
              "0x8012A000 0x80132000 0x80171100 0x80180000 0x801FA800 0x801FEA00"
}
$r = $Ranges.Split(" ", [StringSplitOptions]::RemoveEmptyEntries)
& "$here\launch_state.ps1" -State $State -Build $Build -Hidden:$Hidden | Out-Null
python "$here\ram_census.py" canary @r
$proc = $null
if ($Tool) {
    $a = $Tool.Split(" ", [StringSplitOptions]::RemoveEmptyEntries) + @("--timeout", "600")
    $proc = Start-Process python -ArgumentList $a -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput ".emu\census\$Name.tool.log" -RedirectStandardError ".emu\census\$Name.tool.err"
    Start-Sleep -Seconds 3
}
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$here\drive.ps1" -Seq $Seq | Out-Null
if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -Confirm:$false; Start-Sleep -Seconds 2 }
python "$here\ram_census.py" dump $Name | Out-Null
python "$here\ram_census.py" check @r | Tee-Object -FilePath ".emu\census\$Name.txt"
