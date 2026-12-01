[CmdletBinding()]
param(
    [string]$GameExe,
    [string]$FidelityFXDir,
    [string]$VictoryExe,
    [ValidateSet('series-s','series-x')][string]$Console = 'series-s',
    [ValidateRange(1,12)][int]$Jobs = 4,
    [switch]$Build,
    [switch]$Prebuild,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
if (-not $GameExe) { $GameExe = (Read-Host 'Full path to your own game EXE').Trim('"') }
$GameExe = (Resolve-Path -LiteralPath $GameExe).Path
if (-not (Test-Path -LiteralPath $GameExe -PathType Leaf) -or [IO.Path]::GetExtension($GameExe) -ne '.exe') { throw 'Select the game EXE.' }
$env:VICTORY_GAME_DIR = Split-Path -Parent $GameExe
if ($FidelityFXDir) { $env:VICTORY_FIDELITYFX_DIR = (Resolve-Path -LiteralPath $FidelityFXDir).Path }
if (-not $env:VICTORY_FIDELITYFX_DIR -or -not (Test-Path -LiteralPath (Join-Path $env:VICTORY_FIDELITYFX_DIR 'amd_fidelityfx_upscaler_dx12.dll') -PathType Leaf)) {
    if ($Console -eq 'series-s') { throw 'Series S needs the PC FidelityFX SDK signedbin directory for correct upscaling. Supply -FidelityFXDir.' }
}
$env:VICTORY_WINDOW_MAX = '1920x1080'
$ram = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
$os = Get-CimInstance Win32_OperatingSystem
$commitGiB = [math]::Round($os.TotalVirtualMemorySize / 1MB, 1)
Write-Host ('RAM: {0:N1} GiB; approximate commit limit: {1} GiB' -f ($ram / 1GB), $commitGiB)
if ($commitGiB -lt 40) { Write-Warning 'Commit limit below 40 GiB. The upstream project reports 33 GB in-world. Close other apps and review the Windows page file on an SSD.' }
Push-Location $PSScriptRoot
try {
    if ($Build) {
        & cargo build --locked --release -p victory -j $Jobs
        if ($LASTEXITCODE -ne 0) { throw "Cargo build failed: $LASTEXITCODE" }
    }
    if (-not $VictoryExe) {
        $target = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { 'target' }
        $VictoryExe = Join-Path $target 'release\victory.exe'
    }
    $VictoryExe = (Resolve-Path -LiteralPath $VictoryExe).Path
    & $VictoryExe config
    if ($LASTEXITCODE -ne 0) { throw 'VIctory configuration check failed.' }
    & $VictoryExe inspect $GameExe
    if ($LASTEXITCODE -ne 0) { throw 'Game EXE inspection failed.' }
    if ($CheckOnly) { return }
    if ($Prebuild) {
        $inputs = @((Join-Path $env:VICTORY_GAME_DIR 'shaders.rpf'), $GameExe, (Join-Path $env:VICTORY_GAME_DIR 'XboxBvhBuilder.dll'), (Join-Path $env:VICTORY_GAME_DIR 'amd_fidelityfx_upscaler_xbox.dll'))
        foreach ($file in $inputs) { if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing prebuild input: $file" } }
        & $VictoryExe translate --cache --pipelines --jobs $Jobs @inputs
        if ($LASTEXITCODE -ne 0) { throw "Shader/pipeline prebuild failed: $LASTEXITCODE" }
    }
    & $VictoryExe run $GameExe --console $Console --execute
    if ($LASTEXITCODE -ne 0) { throw "VIctory exited with code $LASTEXITCODE. See crashes.log in the configured data directory." }
} finally { Pop-Location }
