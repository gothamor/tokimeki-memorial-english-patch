# Restart the isolated DuckStation from a save state, visible by default.
#
#   powershell.exe -File tools\emu\launch_state.ps1 -State .emu\savestates_backup\X.sav [-Build review_dates] [-Hidden]
#
# -Hidden (or the environment variable TOKI_EMU_HIDDEN=1, which reaches the
# scripts that call this one) starts it with a hidden window, so someone
# working on the same desktop can't send it input; drive.ps1 still finds it.
# -Muted (or TOKI_EMU_MUTED=1) silences it: OutputMuted in the isolated
# copy's settings.ini, set on every launch (so a later launch unmutes).
#
# -Build names a folder under .emu holding a patched CUE, or "orig" for the
# unpatched disc. TOKI_EMU_DIR (e.g. .emu\duckstation2) runs another isolated
# copy instead, so two sessions can test at once (testing.md "A second
# emulator"); give it its own GDB port and set TOKI_GDB_PORT to match.
# NOTE: DuckStation reopens the disc the state was made with, whatever CUE
# is passed, so rebuild candidates into the state's own folder
# (docs/testing.md, "Testing date conversations").
param([Parameter(Mandatory)][string]$State, [string]$Build = "review_dates", [int]$Wait = 9, [switch]$Hidden, [switch]$Muted)
$root = (Get-Location).Path
$emu = if ($env:TOKI_EMU_DIR) { (Resolve-Path $env:TOKI_EMU_DIR).Path } else { "$root\.emu\duckstation" }
# Only this isolated instance, never the user's own DuckStation or another copy.
Get-Process duckstation* -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$emu\*" } | Stop-Process -Force -Confirm:$false
Start-Sleep -Seconds 2
$name = "Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue"
$cue = if ($Build -eq "orig") { "$root\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)\$name" } else { "$root\.emu\$Build\$name" }
$statePath = (Resolve-Path $State).Path
$style = if ($Hidden -or $env:TOKI_EMU_HIDDEN -eq "1") { "Hidden" } else { "Normal" }
$mute = if ($Muted -or $env:TOKI_EMU_MUTED -eq "1") { "true" } else { "false" }
$ini = "$emu\settings.ini"
$text = [IO.File]::ReadAllText($ini) -replace '(?m)^OutputMuted = \w+', "OutputMuted = $mute"
[IO.File]::WriteAllText($ini, $text)
Start-Process "$emu\duckstation-qt-x64-ReleaseLTCG.exe" -WindowStyle $style -ArgumentList '-batch','-statefile',"`"$statePath`"","`"$cue`""
Start-Sleep -Seconds $Wait
"launched $State ($Build)"
