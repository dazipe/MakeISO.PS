# ==============================================================================
# Test-CompanionIso.ps1 - Test companion ISO auto-detection functionality
# ==============================================================================
# This script tests that MakeIso.ps1 correctly detects and uses companion ISO
# files (MakeIso*.iso) in the script's directory.
#
# Tests:
# 1. Copy base script to test directory
# 2. Copy source ISO as companion ISO (MakeIso.iso) to same directory
# 3. Run script without parameters from test directory
# 4. Verify ISO is created with merged content
# 5. Verify companion ISO is excluded from destination
# 6. Verify ISO is bootable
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
$sourceIsoPath = Join-Path $scriptDir "sources\isos\FDOEMCD_Mod_image.iso"
$dataFolderPath = Join-Path $scriptDir "testfolder"

# Temp directory for test artifacts
$tempDir = Join-Path $scriptDir "temp"
$testScriptDir = Join-Path $tempDir "companion_test"
$testScript = Join-Path $testScriptDir "MakeIso.ps1"
$companionIsoPath = Join-Path $testScriptDir "MakeIso.iso"
$outputIso = Join-Path $tempDir "test_companion_iso.iso"

Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "Test: Companion ISO Auto-Detection" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan

# ==============================================================================
# Test 1: Setup test directory with script and companion ISO
# ==============================================================================

Write-Host ""
Write-Host "Test 1: Setup test directory with script and companion ISO" -ForegroundColor Yellow
Write-Host "-" * 80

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

# Create temp directory if needed
if (Test-Path $testScriptDir) {
    Remove-Item $testScriptDir -Recurse -Force
}
New-Item -Path $testScriptDir -ItemType Directory -Force | Out-Null

# Remove old artifacts if exist
if (Test-Path $outputIso) {
    Remove-Item $outputIso -Force
}

Write-Host "Source ISO: $sourceIsoPath"
Write-Host "DataFolder: $dataFolderPath"
Write-Host "Test script: $testScript"
Write-Host "Companion ISO: $companionIsoPath"
Write-Host ""

# Copy base script to test directory
Write-Host "Copying base script to test directory..." -ForegroundColor Cyan
Copy-Item $MakeIsoPath $testScript -Force

# Copy source ISO as companion ISO (MakeIso.iso)
Write-Host "Copying source ISO as companion ISO..." -ForegroundColor Cyan
Copy-Item $sourceIsoPath $companionIsoPath -Force

# Copy test data files to test directory (will be used as DataFolder)
Write-Host "Copying test data files to test directory..." -ForegroundColor Cyan
Copy-Item "$dataFolderPath\readme.txt" $testScriptDir
Copy-Item "$dataFolderPath\test.txt" $testScriptDir

$scriptSize = (Get-Item $testScript).Length
$companionSize = (Get-Item $companionIsoPath).Length
Write-Host "Test script: $scriptSize bytes" -ForegroundColor Green
Write-Host "Companion ISO: $companionSize bytes" -ForegroundColor Green
Write-Host "Test 1: PASS" -ForegroundColor Green

# ==============================================================================
# Test 2: Run script without parameters (should detect companion ISO)
# ==============================================================================

Write-Host ""
Write-Host "Test 2: Run script without parameters (should detect companion ISO)" -ForegroundColor Yellow
Write-Host "-" * 80

Write-Host "Test directory: $testScriptDir"
Write-Host "Running script from test directory..." -ForegroundColor Cyan

# Run script from the test directory (simulating user running from folder with companion ISO)
Push-Location $testScriptDir
try {
    $runResult = & pwsh -File $testScript -NoWait 2>&1
    Write-Host $runResult
} finally {
    Pop-Location
}

# Check ISO was created - when using companion ISO, output is named after DataFolder in parent directory
$parentPath = Split-Path $testScriptDir -Parent
$folderName = Split-Path $testScriptDir -Leaf
$expectedIsoPath = Join-Path $parentPath "$folderName.iso"

if (-not (Test-Path $expectedIsoPath)) {
    Write-Host "ERROR: ISO was not created at expected location: $expectedIsoPath" -ForegroundColor Red
    Write-Host "Looking for ISO in parent directory..." -ForegroundColor Yellow
    Get-ChildItem $parentPath -Filter "*.iso" | ForEach-Object { Write-Host "  Found: $($_.FullName)" }
    exit 1
}

# Move to expected output location for consistency
Move-Item $expectedIsoPath $outputIso -Force

$isoSize = (Get-Item $outputIso).Length
Write-Host "ISO created: $isoSize bytes" -ForegroundColor Green
Write-Host "Test 2: PASS" -ForegroundColor Green

# ==============================================================================
# Test 3: Verify ISO contents
# ==============================================================================

Write-Host ""
Write-Host "Test 3: Verify ISO contents" -ForegroundColor Yellow
Write-Host "-" * 80

# Use isoinfo to list ISO contents
$isoinfo = Join-Path $scriptDir "tools\isoinfo.exe"
Write-Host "Checking ISO contents with isoinfo..."
$isoContents = & $isoinfo -l -i $outputIso 2>&1 | Out-String

if ($Verbose) {
    Write-Host "ISO Contents:" -ForegroundColor Gray
    Write-Host $isoContents -ForegroundColor Gray
}

# Check for boot file (from companion ISO) - case insensitive (ISO 9660 uppercases names)
if ($isoContents -notmatch "FREEDOS.*\.IMG") {
    Write-Host "ERROR: Boot file (freedos_144.img) not found in ISO" -ForegroundColor Red
    exit 1
}
Write-Host "Found: FREEDOS_144.IMG (from companion ISO)"

# Check for data files - case insensitive
if ($isoContents -notmatch "README.*\.TXT") {
    Write-Host "ERROR: Data file (readme.txt) not found in ISO" -ForegroundColor Red
    exit 1
}
Write-Host "Found: README.TXT (from data folder)"

if ($isoContents -notmatch "TEST.*\.TXT") {
    Write-Host "ERROR: Data file (test.txt) not found in ISO" -ForegroundColor Red
    exit 1
}
Write-Host "Found: TEST.TXT (from data folder)"

# Check that the script itself is NOT in the ISO (self-exclusion)
$scriptNameForCheck = Split-Path $testScript -Leaf
$scriptNameUpper = ($scriptNameForCheck -replace '\.ps1$', '.PS1').ToUpper()
if ($isoContents -match [regex]::Escape($scriptNameUpper)) {
    Write-Host "ERROR: Script file ($scriptNameUpper) should NOT be in ISO" -ForegroundColor Red
    exit 1
}
Write-Host "Verified: Script itself is NOT in ISO (self-exclusion works)"

# Check that the companion ISO is NOT in the ISO (companion exclusion)
$companionIsoName = Split-Path $companionIsoPath -Leaf
$companionIsoNameUpper = $companionIsoName.ToUpper()
if ($isoContents -match [regex]::Escape($companionIsoNameUpper)) {
    Write-Host "ERROR: Companion ISO file ($companionIsoNameUpper) should NOT be in ISO" -ForegroundColor Red
    exit 1
}
Write-Host "Verified: Companion ISO is NOT in ISO (companion exclusion works)"

Write-Host "Test 3: PASS" -ForegroundColor Green

# ==============================================================================
# Test 4: Verify bootability
# ==============================================================================

Write-Host ""
Write-Host "Test 4: Verify bootability" -ForegroundColor Yellow
Write-Host "-" * 80

# Run boot test using Test-BootPatterns.ps1 (same approach as Test-FreeDOS-SourceIso.ps1)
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

if ($testExitCode -ne 0) {
    Write-Host "ERROR: Boot test failed" -ForegroundColor Red
    if (-not $KeepOutput) {
        Remove-Item $outputIso -Force -ErrorAction SilentlyContinue
        Remove-Item $testScriptDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    exit 1
}

Write-Host "Test 4: PASS" -ForegroundColor Green

# ==============================================================================
# Cleanup
# ==============================================================================

Write-Host ""
Write-Host "-" * 80

if ($KeepOutput) {
    Write-Host "Keeping test artifacts:" -ForegroundColor Yellow
    Write-Host "  Test script: $testScript"
    Write-Host "  Companion ISO: $companionIsoPath"
    Write-Host "  Output ISO: $outputIso"
} else {
    Write-Host "Cleaning up test artifacts..." -ForegroundColor Yellow
    Remove-Item $outputIso -Force -ErrorAction SilentlyContinue
    Remove-Item $testScriptDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "=" * 80 -ForegroundColor Green
Write-Host "Test: Companion ISO Auto-Detection - ALL TESTS PASSED" -ForegroundColor Green
Write-Host "=" * 80 -ForegroundColor Green
exit 0