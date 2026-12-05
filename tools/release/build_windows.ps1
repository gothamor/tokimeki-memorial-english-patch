# Build the Windows app for a release, run its tests, and write the checksums.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/release/build_windows.ps1
#       [-Out dist] [-Cue <original game.cue>] [-Jai <jai.exe>] [-SkipTests]
#
# The release workflow (.github/workflows/release.yml) runs this on the
# self-hosted runner, the one machine with the Jai compiler; it works the same
# by hand (docs/releasing.md). What it does:
#
#   1. jai app/build.jai - out=<Out>: TokimekiPatcher.exe, the one file
#      released, and tokipatch-cli.exe, built only for the checks in 3 and 4
#      (release build, the bundle app/data/english.tkp embedded).
#   2. The Jai tests: app/tests/*_test.jai, and native/tests/recomp_test.jai
#      when clang is found (PATH, TKN_CLANG_DIR, or the launcher's download in
#      %LOCALAPPDATA%\TokimekiNative\toolchain).
#   3. tokipatch-cli.exe --version must print app/src/version.jai's APP_VERSION.
#   4. With the original disc (-Cue or TOKI_CUE): python -m tokipatch and
#      tokipatch-cli.exe patch it into a temp folder and the outputs must be
#      byte-identical. The patched game is deleted afterwards and never
#      leaves the machine; only the hashes are printed.
#   5. <Out>\SHA256SUMS.txt for TokimekiPatcher.exe.

param(
    [string]$Out = "dist",
    [string]$Cue = $env:TOKI_CUE,
    [string]$Jai = $env:JAI,
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root

# SHA-256 of a file, lowercase hex. (.NET directly: Get-FileHash can't load in
# Windows PowerShell 5.1 started from PowerShell 7, whose module path it inherits.)
function Get-Sha256([string]$path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($path)
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream)) -replace '-', '').ToLower() }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Invoke-Checked([string]$exe, [string[]]$arguments) {
    Write-Host "> $exe $($arguments -join ' ')"
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "$exe failed with exit code $LASTEXITCODE" }
}

# --- The compiler
if (-not $Jai) {
    $cmd = Get-Command jai -ErrorAction SilentlyContinue
    if ($cmd) { $Jai = $cmd.Source }
}
if (-not $Jai -or -not (Test-Path $Jai)) {
    throw "No Jai compiler: put jai on PATH or set JAI to the path of jai.exe"
}
$jaiHome = Split-Path (Split-Path $Jai)
$changelog = Join-Path $jaiHome 'CHANGELOG.txt'
$jaiVersion = if (Test-Path $changelog) { (Get-Content $changelog -TotalCount 1) } else { '(version unknown)' }
Write-Host "Jai: $Jai, $jaiVersion"

$match = Select-String -Path 'app/src/version.jai' -Pattern 'APP_VERSION :: "([^"]+)"'
if (-not $match) { throw "APP_VERSION not found in app/src/version.jai" }
$appVersion = $match.Matches[0].Groups[1].Value
Write-Host "App version: $appVersion"

# --- 1. Build
$outDir = [IO.Path]::GetFullPath((Join-Path $root $Out))
New-Item -ItemType Directory -Force $outDir | Out-Null
foreach ($f in 'TokimekiPatcher.exe', 'TokimekiPatcher.pdb', 'tokipatch-cli.exe', 'tokipatch-cli.pdb', 'SHA256SUMS.txt') {
    $p = Join-Path $outDir $f
    if (Test-Path $p) { Remove-Item -Force $p }
}
Invoke-Checked $Jai @('app/build.jai', '-', "out=$outDir")
foreach ($f in 'TokimekiPatcher.exe', 'tokipatch-cli.exe') {
    if (-not (Test-Path (Join-Path $outDir $f))) { throw "The build didn't write $f" }
}

# --- 2. Tests
if (-not $SkipTests) {
    foreach ($t in 'engine_test', 'crt_test', 'settings_test', 'save_test', 'pictures_test', 'update_test') {
        Invoke-Checked $Jai @("app/tests/$t.jai")
        # pictures_test decodes every BS still when it's given the disc.
        $testArgs = @()
        if ($t -eq 'pictures_test' -and $Cue) { $testArgs = @('--disc', $Cue) }
        Invoke-Checked (Join-Path $root "app/tests/$t.exe") $testArgs
    }
    if (-not $env:TKN_CLANG_DIR) {
        $dl = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'TokimekiNative\toolchain') -Directory -ErrorAction SilentlyContinue |
              Where-Object { Test-Path (Join-Path $_.FullName 'bin\clang.exe') } | Select-Object -First 1
        if ($dl) { $env:TKN_CLANG_DIR = Join-Path $dl.FullName 'bin' }
    }
    $haveClang = $env:TKN_CLANG_DIR -or (Get-Command clang -ErrorAction SilentlyContinue)
    if ($haveClang) {
        Invoke-Checked $Jai @('native/tests/recomp_test.jai')
        Invoke-Checked (Join-Path $root 'native/tests/recomp_test.exe') @()
    } else {
        Write-Warning "recomp_test skipped: no clang (PATH, TKN_CLANG_DIR or the launcher's toolchain download)"
    }
}

# --- 3. The version it reports
$cli = Join-Path $outDir 'tokipatch-cli.exe'
$reported = (& $cli --version | Out-String).Trim()
if ($reported -ne "tokipatch-cli $appVersion") { throw "tokipatch-cli --version printed '$reported', expected 'tokipatch-cli $appVersion'" }
Write-Host "Version check: $reported"

# --- 4. Same output as the Python patcher (only where the disc is)
if ($Cue) {
    if (-not (Test-Path $Cue)) { throw "TOKI_CUE / -Cue doesn't exist: $Cue" }
    $tempBase = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
    $tmp = Join-Path $tempBase ("toki-equiv-" + [Guid]::NewGuid().ToString('N'))
    try {
        $python = if (Get-Command python -ErrorAction SilentlyContinue) { 'python' } else { 'py' }
        Invoke-Checked $python @('-m', 'tokipatch', $Cue, '-o', "$tmp\py", '--force')
        Invoke-Checked $cli @($Cue, '-o', "$tmp\cli", '--force', '--verify')
        $a = Get-ChildItem "$tmp\py" -File | Sort-Object Name
        $b = Get-ChildItem "$tmp\cli" -File | Sort-Object Name
        if (($a.Name -join '|') -ne ($b.Name -join '|')) { throw "Different files: $($a.Name -join ', ') / $($b.Name -join ', ')" }
        foreach ($f in $a) {
            $ha = Get-Sha256 $f.FullName
            $hb = Get-Sha256 (Join-Path "$tmp\cli" $f.Name)
            if ($ha -ne $hb) { throw "Not byte-identical to the Python patcher: $($f.Name)" }
            Write-Host "identical  $ha  $($f.Name)"
        }
    } finally {
        if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    }
} else {
    Write-Host "Equivalence with the Python patcher skipped (no TOKI_CUE)."
}

# --- 5. Checksums
$sums = foreach ($f in @('TokimekiPatcher.exe')) {
    "{0}  {1}" -f (Get-Sha256 (Join-Path $outDir $f)), $f
}
Set-Content -Path (Join-Path $outDir 'SHA256SUMS.txt') -Value $sums -Encoding ascii
$sums | ForEach-Object { Write-Host $_ }
Write-Host "Done: $outDir"
