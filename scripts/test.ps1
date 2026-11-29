#Requires -Version 5.1
<#
.SYNOPSIS
    Run the host-side unit tests (no device required).

.DESCRIPTION
    Uses the hvigor bundled in DevEco Studio, same as scripts\build.ps1.
    A passing build is not proof: hvigor reports BUILD SUCCESSFUL even when test
    cases fail, so this script reads the result file and fails on any failure.

    Result file:
        entry\.test\default\intermediates\test\coverage_data\test_result.txt

.PARAMETER DevEcoHome
    DevEco Studio installation directory. Defaults to $env:DEVECO_HOME or
    "D:\DevEco Studio".

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\test.ps1
#>
[CmdletBinding()]
param(
    [string]$DevEcoHome = $(if ($env:DEVECO_HOME) { $env:DEVECO_HOME } else { 'D:\DevEco Studio' })
)

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$hvigor = Join-Path $DevEcoHome 'tools\hvigor\bin\hvigorw.bat'
$nodeHome = Join-Path $DevEcoHome 'tools\node'
$sdkHome = Join-Path $DevEcoHome 'sdk'
$resultFile = Join-Path $projectRoot 'entry\.test\default\intermediates\test\coverage_data\test_result.txt'

if (-not (Test-Path -LiteralPath $hvigor)) {
    throw "hvigor not found: $hvigor. Pass -DevEcoHome <DevEco Studio dir>."
}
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

# A stale result file would make a failed run look green.
if (Test-Path -LiteralPath $resultFile) {
    Remove-Item -LiteralPath $resultFile -Force
}

Push-Location $projectRoot
try {
    Write-Host '>> hvigor test (host-side unit tests)' -ForegroundColor Cyan
    & $hvigor --mode module -p "module=entry@default" -p "product=default" -p "testTypes=unit" test --no-daemon
    if ($LASTEXITCODE -ne 0) {
        throw "hvigor test failed with exit code $LASTEXITCODE"
    }
}
finally {
    Pop-Location
}

if (-not (Test-Path -LiteralPath $resultFile)) {
    throw "No test result at $resultFile. The test task did not run any case."
}

$summary = Get-Content -LiteralPath $resultFile | Where-Object { $_ -match '^Tests run:' } | Select-Object -Last 1
if (-not $summary) {
    throw "Result file has no summary line: $resultFile"
}

Write-Host ''
Write-Host $summary -ForegroundColor Green

$failed = $summary -notmatch 'Failure: 0, Error: 0'
if ($failed) {
    Write-Host 'Failed or errored cases:' -ForegroundColor Red
    $lines = Get-Content -LiteralPath $resultFile
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^result=(Error|Failure)') {
            Write-Host ("  " + $lines[$i - 1]) -ForegroundColor Red
        }
    }
    throw 'Unit tests failed.'
}

Write-Host 'All unit tests passed.' -ForegroundColor Green
