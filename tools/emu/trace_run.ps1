# Run a scripted scene (xmas_run.ps1, meet_run.ps1, date_run.ps1, ...) with
# the text tracer attached, so the run's text lands in .emu\trace\<Name>.jsonl.
#
#   powershell.exe -File tools\emu\trace_run.ps1 -Name y1 -Seconds 150 `
#       -Run "xmas_run.ps1 -Tool 'tools/emu/force_event.py 2 1' -Presses 30"
#
# -Run is a script in tools\emu with its arguments; it runs in the
# background. DuckStation's GDB stub accepts a second client and then mixes
# up both conversations, so the tracer attaches only once no forcer
# (force_*.py, break_set.py) is running, at least -Delay seconds in (default
# 15). Forcers detach as soon as they have set things up, so the scene's
# text is traced. Report: python tools/text_coverage.py (testing.md "Text
# trace").
param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Run,
      [int]$Seconds = 150, [int]$Delay = 15)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
New-Item -ItemType Directory -Force .emu\trace | Out-Null
Remove-Item ".emu\trace\$Name.jsonl" -ErrorAction SilentlyContinue
$script, $rest = $Run -split " ", 2
$rest = $rest -replace "'", '"'     # -File mode only knows double quotes
$proc = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$here\$script`" $rest" `
    -WindowStyle Hidden -PassThru -RedirectStandardOutput ".emu\trace\$Name.run.log" -RedirectStandardError ".emu\trace\$Name.run.err"
$t0 = Get-Date
function Test-Forcer {
    @(Get-CimInstance Win32_Process -Filter "Name like 'python%'" |
      Where-Object { $_.CommandLine -match "force_|break_set|long_line" }).Count -gt 0
}
while (((Get-Date) - $t0).TotalSeconds -lt $Delay -or (Test-Forcer)) {
    if ($proc.HasExited) { break }
    Start-Sleep -Milliseconds 500
}
& python "$here\text_trace.py" "$Seconds" --out ".emu/trace/$Name.jsonl" --wait 5 2>&1 | Select-Object -Last 1
if (-not $proc.WaitForExit(600000)) { Stop-Process -Id $proc.Id -Force }
Get-Content ".emu\trace\$Name.run.log" -ErrorAction SilentlyContinue | Select-Object -Last 1
