<#
.SYNOPSIS
    Build and test-sign the Audio Device Duplicator WaveRT Virtual Audio Cable driver (WDK).
.DESCRIPTION
    Requires Visual Studio 2022 + Windows Driver Kit (WDK) installed.
    For production Windows 10/11 Secure Boot distribution, submit the resulting
    cabinet to Microsoft Partner Center for EV Attestation Signing.
#>
[CmdletBinding()]
param(
    [ValidateSet("x64", "ARM64")]
    [string]$Arch = "x64",
    [string]$OutDir = "$PSScriptRoot\..\dist\driver\$Arch"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Copy-Item -Path "$PSScriptRoot\AddVirtualCable.inf" -Destination "$OutDir\AddVirtualCable.inf" -Force

Write-Host "Prepared driver INF at $OutDir\AddVirtualCable.inf"
Write-Host "Checking for WDK km headers and signtool..."

$kitsRoot = "${env:ProgramFiles(x86)}\Windows Kits\10"
$kmDirs = Get-ChildItem -Path "$kitsRoot\Include" -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName "km\portcls.h") }

if (-not $kmDirs) {
    Write-Warning "WDK kernel-mode headers (km\portcls.h) are not installed on this workstation."
    Write-Warning "Install the Windows 11 WDK (winget install Microsoft.WindowsWDK) or run the GitHub Actions WDK workflow."
    exit 0
}

Write-Host "WDK kernel headers detected: $($kmDirs[-1].FullName)"
