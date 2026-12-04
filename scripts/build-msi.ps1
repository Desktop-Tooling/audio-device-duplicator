[CmdletBinding()]
param(
    [string]$Version = (Get-Content -Raw "$PSScriptRoot\..\VERSION").Trim(),
    [string]$VelloBridgeDir = $(if ($env:VELLO_BRIDGE_DIR) { $env:VELLO_BRIDGE_DIR } else { "Z:\code\github.com\dlang-supplemental\vello-d\vello_bridge\target\release" })
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path "$PSScriptRoot\..").Path
$stageDir = Join-Path $repoRoot "dist\stage-msi"
$msiOut   = Join-Path $repoRoot "dist\AudioDeviceDuplicator-$Version-x64.msi"

if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
New-Item -ItemType Directory -Force -Path $stageDir, (Join-Path $stageDir "driver") | Out-Null

$required = @(
    (Join-Path $repoRoot "bin\audio-device-duplicator.exe"),
    (Join-Path $repoRoot "bin\audio-device-duplicator-gui.exe"),
    (Join-Path $repoRoot "bin\add_apo.dll"),
    (Join-Path $VelloBridgeDir "vello_bridge.dll"),
    (Join-Path $repoRoot "help.sdl")
)
foreach ($f in $required) {
    if (-not (Test-Path $f)) { throw "Missing required staged artifact: $f" }
    Copy-Item -Path $f -Destination $stageDir -Force
}

Copy-Item -Path (Join-Path $repoRoot "driver\AddVirtualCable.inf") -Destination (Join-Path $stageDir "driver") -Force
Copy-Item -Path (Join-Path $repoRoot "driver\README.md") -Destination (Join-Path $stageDir "driver") -Force

$wxs = Join-Path $repoRoot "packaging\wix\AudioDeviceDuplicator.wxs"
& wix build $wxs -arch x64 -d "StageDir=$stageDir" -o $msiOut
if ($LASTEXITCODE -ne 0) { throw "wix build failed with exit code $LASTEXITCODE" }

Write-Host "Built MSI: $msiOut"
