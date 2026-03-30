# ==============================================================================
# Prepare-FreeDOS-SystemFolder.ps1 - Create FreeDOS ISO from SystemFolder
# ==============================================================================
# This script creates a FreeDOS bootable ISO using -SystemFolder and -BootImage
# and then calls Test-BootPatterns.ps1 to verify it boots correctly.
# ==============================================================================

param(
    [int]$Timeout = 10,
    [switch]$KeepOutput,
    [switch]$Verbose
)

$ErrorActionPreference = "Stop"

# Get paths
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir
$MakeIsoPath = Join-Path $rootDir "MakeIso.ps1"
$TestBootPatternsPath = Join-Path $scriptDir "lib\Test-BootPatterns.ps1"
$sourceFolder = Join-Path $scriptDir "sources\freedos"
$bootImagePath = Join-Path $scriptDir "sources\freedos\freedos_144.img"
$outputIso = Join-Path $scriptDir "test_freedos_systemfolder.iso"

Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "Prepare: FreeDOS ISO from SystemFolder" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan

# Validate prerequisites
if (-not (Test-Path $MakeIsoPath)) {
    Write-Host "ERROR: MakeIso.ps1 not found at: $MakeIsoPath" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $sourceFolder)) {
    Write-Host "ERROR: Source folder not found: $sourceFolder" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $bootImagePath)) {
    Write-Host "ERROR: Boot image not found: $bootImagePath" -ForegroundColor Red
    exit 1
}

Write-Host "Source: $sourceFolder"
Write-Host "Boot Image: $bootImagePath"
Write-Host "Destination: $outputIso"
Write-Host ""

# Remove old ISO if exists
if (Test-Path $outputIso) {
    Remove-Item $outputIso -Force
}

# Create ISO
Write-Host "Creating ISO..." -ForegroundColor Cyan
& $MakeIsoPath -SystemFolder $sourceFolder -BootImage $bootImagePath -Destination $outputIso 2>&1 | ForEach-Object { Write-Host $_ }

if (-not (Test-Path $outputIso)) {
    Write-Host "ERROR: ISO was not created" -ForegroundColor Red
    exit 1
}

$isoSize = (Get-Item $outputIso).Length
Write-Host "ISO created: $isoSize bytes" -ForegroundColor Green
Write-Host ""

# Run boot test
Write-Host "Running boot test..." -ForegroundColor Cyan
Write-Host ""

$testArgs = @(
    "-IsoPath", $outputIso,
    "-BootType", "FreeDOS",
    "-Timeout", $Timeout
)

if ($KeepOutput) {
    $testArgs += "-KeepOutput"
}

& pwsh -File $TestBootPatternsPath @testArgs
$testExitCode = $LASTEXITCODE

# Cleanup ISO file unless KeepOutput is specified
if (-not $KeepOutput) {
    if (Test-Path $outputIso) {
        Remove-Item $outputIso -Force -ErrorAction SilentlyContinue
        Write-Host "Cleaned up: $outputIso"
    }
}

exit $testExitCode