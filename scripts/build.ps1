#Requires -Version 5.1
<#
.SYNOPSIS
    Build the OpenCode Harmony HAP with the hvigor bundled in DevEco Studio.

.DESCRIPTION
    This repository does not ship a hvigor wrapper. The build uses the toolchain
    installed with DevEco Studio, so no global npm/node setup is required.

    Artifact:
        entry\build\default\outputs\default\entry-<product>-signed.hap
    If signing is not configured locally the HAP is unsigned and cannot be
    installed on a device; run scripts\signing.ps1 -Action on first.

.PARAMETER Mode
    debug (default) or release.

.PARAMETER Product
    Product name from build-profile.json5 (default: default).

.PARAMETER Clean
    Run the clean task before assembling.

.PARAMETER DevEcoHome
    DevEco Studio installation directory. Defaults to $env:DEVECO_HOME or
    "D:\DevEco Studio".

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\build.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -Mode release -Clean
#>
[CmdletBinding()]
param(
    [ValidateSet('debug', 'release')]
    [string]$Mode = 'debug',

    [string]$Product = 'default',

    [switch]$Clean,

    [string]$DevEcoHome = $(if ($env:DEVECO_HOME) { $env:DEVECO_HOME } else { 'D:\DevEco Studio' })
)

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$hvigor = Join-Path $DevEcoHome 'tools\hvigor\bin\hvigorw.bat'
$nodeHome = Join-Path $DevEcoHome 'tools\node'
$sdkHome = Join-Path $DevEcoHome 'sdk'

if (-not (Test-Path -LiteralPath $hvigor)) {
    throw "hvigor not found: $hvigor. Pass -DevEcoHome <DevEco Studio dir>."
}

# Pin the toolchain so the build does not depend on whatever is on PATH.
if (Test-Path -LiteralPath (Join-Path $nodeHome 'node.exe')) {
    $env:NODE_HOME = $nodeHome
    # hvigorw.bat runs %NODE_EXE% --version unquoted, so a DevEco Studio install
    # path that contains spaces breaks unless node.exe is reachable via PATH.
    # Prepend the bundled node so the launcher resolves it from PATH directly.
    $env:Path = "$nodeHome;$env:Path"
}
if (Test-Path -LiteralPath $sdkHome) {
    $env:DEVECO_SDK_HOME = $sdkHome
}

Push-Location $projectRoot
try {
    if ($Clean) {
        Write-Host '>> hvigor clean' -ForegroundColor Cyan
        & $hvigor --mode module -p "product=$Product" -p "buildMode=$Mode" clean --no-daemon
        if ($LASTEXITCODE -ne 0) {
            throw "hvigor clean failed with exit code $LASTEXITCODE"
        }
    }

    Write-Host ">> hvigor assembleHap (product=$Product, buildMode=$Mode)" -ForegroundColor Cyan
    $started = Get-Date
    & $hvigor --mode module -p "product=$Product" -p "buildMode=$Mode" assembleHap --no-daemon
    if ($LASTEXITCODE -ne 0) {
        throw "hvigor assembleHap failed with exit code $LASTEXITCODE"
    }
    $elapsed = (Get-Date) - $started

    $outputDir = Join-Path $projectRoot "entry\build\$Product\outputs\$Product"
    $haps = @()
    if (Test-Path -LiteralPath $outputDir) {
        $haps = @(Get-ChildItem -LiteralPath $outputDir -Filter '*.hap' -File | Sort-Object Name)
    }

    Write-Host ''
    Write-Host ("Build succeeded in {0:N1}s" -f $elapsed.TotalSeconds) -ForegroundColor Green
    if ($haps.Count -eq 0) {
        Write-Warning "No HAP found under $outputDir"
        exit 0
    }
    foreach ($hap in $haps) {
        Write-Host ("  {0}  ({1:N0} KB)" -f $hap.FullName, ($hap.Length / 1KB))
    }
    if (-not ($haps.Name -like '*signed*')) {
        Write-Warning 'Only an unsigned HAP was produced. Run: powershell -File scripts\signing.ps1 -Action on'
    }
}
finally {
    Pop-Location
}
