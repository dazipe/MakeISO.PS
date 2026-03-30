# ==============================================================================
# Test-ISOLINUX-SourceIso.ps1 - Test ISOLINUX boot from SourceIso
# ==============================================================================
# This script creates an ISOLINUX bootable ISO using -SourceIso and -DataFolder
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
$sourceIsoPath = Join-Path $scriptDir "sources\isos\TinyCorePure64-17.0.iso"
$dataFolderPath = Join-Path $scriptDir "testfolder"
$outputIso = Join-Path $scriptDir "test_isolinux_sourceiso.iso"

Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "Test: ISOLINUX Boot from SourceIso" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan

# Validate prerequisites
if (-not (Test-Path $MakeIsoPath)) {
    Write-Host "ERROR: MakeIso.ps1 not found at: $MakeIsoPath" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $sourceIsoPath)) {
    Write-Host "ERROR: Source ISO not found: $sourceIsoPath" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $dataFolderPath)) {
    Write-Host "ERROR: DataFolder not found: $dataFolderPath" -ForegroundColor Red
    exit 1
}

Write-Host "Source ISO: $sourceIsoPath"
Write-Host "DataFolder: $dataFolderPath"
Write-Host "Destination: $outputIso"
Write-Host ""

# Remove old ISO if exists
if (Test-Path $outputIso) {
    Remove-Item $outputIso -Force
}

# Create ISO
Write-Host "Creating ISO..." -ForegroundColor Cyan
& $MakeIsoPath -SourceIso $sourceIsoPath -DataFolder $dataFolderPath -Destination $outputIso 2>&1 | ForEach-Object { Write-Host $_ }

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
    "-BootType", "ISOLINUX",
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