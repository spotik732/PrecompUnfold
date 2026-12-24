<#
.SYNOPSIS
    Installs or uninstalls PrecompUnfold.aex for Adobe After Effects on Windows (x64).
.EXAMPLE
    .\install.ps1
    .\install.ps1 -Uninstall
#>
param(
    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"

$DestDir  = "C:\Program Files\Adobe\Common\Plug-ins\7.0\MediaCore"
$DestFile = Join-Path $DestDir "PrecompUnfold.aex"

# Verify Administrator privileges (required to write into C:\Program Files)
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Administrator privileges are required to modify '$DestDir'." -ForegroundColor Yellow
    Write-Host "Right-click PowerShell -> 'Run as administrator', then re-run this script." -ForegroundColor Yellow
    exit 1
}

if ($Uninstall) {
    if (Test-Path $DestFile) {
        Write-Host "Removing $DestFile..."
        Remove-Item -Path $DestFile -Force
        Write-Host "PrecompUnfold uninstalled. Restart Adobe After Effects." -ForegroundColor Green
    } else {
        Write-Host "PrecompUnfold.aex is not installed in $DestDir." -ForegroundColor Cyan
    }
    exit 0
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot  = Split-Path -Parent $ScriptDir

$Candidates = @(
    (Join-Path $ScriptDir "PrecompUnfold.aex"),
    (Join-Path $RepoRoot  "PrecompUnfold.aex"),
    (Join-Path $RepoRoot  "build_win\PrecompUnfold.aex")
)

$SrcFile = $Candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $SrcFile) {
    Write-Error "PrecompUnfold.aex not found next to install.ps1 or in build_win\. Download the Windows release zip or build with build_win.bat."
    exit 1
}

if (-not (Test-Path $DestDir)) {
    New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
}

Write-Host "Installing $SrcFile -> $DestFile"
Copy-Item -Path $SrcFile -Destination $DestFile -Force
try {
    Unblock-File -Path $DestFile -ErrorAction SilentlyContinue
} catch {}

Write-Host "Installed successfully! Restart Adobe After Effects to activate PrecompUnfold." -ForegroundColor Green
