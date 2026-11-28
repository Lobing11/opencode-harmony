#Requires -Version 5.1
<#
.SYNOPSIS
    Keep the local signing configuration out of version control.

.DESCRIPTION
    build-profile.json5 is tracked, but the signingConfigs block inside it holds
    an absolute certificate path and DevEco-encrypted passwords. Those are
    machine bound and must never reach the public repository.

    The committed copy has no signingConfigs, so a fresh clone can build but not
    sign. This script manages the local copy:

        capture  Save the current (signing enabled) build-profile.json5 to
                 signing\build-profile.local.json5, which is gitignored.
        on       Restore that local copy and mark build-profile.json5
                 skip-worktree so it never shows up as a pending change.
        off      Drop skip-worktree and restore the committed, sanitized copy.
        status   Show what is currently in effect.

    Re-run capture after DevEco regenerates the signature (e.g. new bundle name
    or a new certificate).

.PARAMETER Action
    capture | on | off | status

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\signing.ps1 -Action on
#>
[CmdletBinding()]
param(
    [ValidateSet('capture', 'on', 'off', 'status')]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$profilePath = Join-Path $projectRoot 'build-profile.json5'
$localDir = Join-Path $projectRoot 'signing'
$localCopy = Join-Path $localDir 'build-profile.local.json5'
$relProfile = 'build-profile.json5'

function Test-SigningEnabled {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $text = Get-Content -LiteralPath $Path -Raw
    return ($text -match '"signingConfigs"\s*:\s*\[\s*\{')
}

function Test-SkipWorktree {
    $output = & git -C $projectRoot ls-files -v $relProfile 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $output) { return $false }
    return ($output -match '^S')
}

function Assert-GitRepo {
    if (-not (Test-Path -LiteralPath (Join-Path $projectRoot '.git'))) {
        throw "Not a git repository: $projectRoot"
    }
}

switch ($Action) {
    'capture' {
        if (-not (Test-SigningEnabled -Path $profilePath)) {
            throw "No signingConfigs in $profilePath. Enable signing in DevEco Studio (File > Project Structure > Signing Configs) first."
        }
        New-Item -ItemType Directory -Force -Path $localDir | Out-Null
        Copy-Item -LiteralPath $profilePath -Destination $localCopy -Force
        Write-Host "Saved local signing profile: $localCopy" -ForegroundColor Green
        Write-Host 'This path is gitignored; commit only the sanitized build-profile.json5.' -ForegroundColor DarkGray
    }

    'on' {
        Assert-GitRepo
        if (-not (Test-Path -LiteralPath $localCopy)) {
            throw "No saved local profile at $localCopy. Run -Action capture while signing is enabled, or configure signing in DevEco Studio."
        }
        if (-not (Test-SigningEnabled -Path $localCopy)) {
            throw "$localCopy has no signingConfigs. Re-run -Action capture after enabling signing in DevEco Studio."
        }
        & git -C $projectRoot update-index --no-skip-worktree $relProfile 2>$null
        Copy-Item -LiteralPath $localCopy -Destination $profilePath -Force
        & git -C $projectRoot update-index --skip-worktree $relProfile
        if ($LASTEXITCODE -ne 0) {
            throw 'git update-index --skip-worktree failed. Is build-profile.json5 tracked yet?'
        }
        Write-Host 'Local signing enabled; build-profile.json5 is now skip-worktree.' -ForegroundColor Green
        Write-Host 'git will ignore local edits to it until you run -Action off.' -ForegroundColor DarkGray
    }

    'off' {
        Assert-GitRepo
        & git -C $projectRoot update-index --no-skip-worktree $relProfile 2>$null
        & git -C $projectRoot checkout -- $relProfile
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not restore the committed build-profile.json5.'
        }
        Write-Host 'Restored the committed build-profile.json5 (signing removed).' -ForegroundColor Green
        Write-Host 'Builds still work, but the HAP is unsigned until signing is enabled again.' -ForegroundColor DarkGray
    }

    'status' {
        $enabled = Test-SigningEnabled -Path $profilePath
        $hasLocal = Test-Path -LiteralPath $localCopy
        $skip = $false
        if (Test-Path -LiteralPath (Join-Path $projectRoot '.git')) {
            $skip = Test-SkipWorktree
        }
        Write-Host ('working copy signing : {0}' -f $(if ($enabled) { 'enabled' } else { 'not configured' }))
        Write-Host ('saved local profile  : {0}' -f $(if ($hasLocal) { $localCopy } else { 'none' }))
        Write-Host ('skip-worktree        : {0}' -f $(if ($skip) { 'yes' } else { 'no' }))
    }
}
