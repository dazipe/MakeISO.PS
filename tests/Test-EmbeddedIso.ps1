# ==============================================================================
# Test-EmbeddedIso.ps1 - Test embedded ISO functionality
# ==============================================================================
# This script tests that MakeIso.ps1 correctly creates and uses embedded ISOs.
#
# Tests:
# 1. Copy base script and embed FreeDOS ISO into the copy
# 2. Run embedded script without parameters (uses current folder as data)
# 3. Verify ISO is created in parent folder
# 4. Verify ISO is bootable using Test-BootPatterns.ps1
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
$embeddedScript = Join-Path $tempDir "MakeIso_EmbeddedIso_Test.ps1"
$outputIso = Join-Path $tempDir "test_embedded_iso.iso"

Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "Test: Embedded ISO Functionality" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan

# ==============================================================================
# Test 1: Create embedded script from ISO
# ==============================================================================

Write-Host ""
Write-Host "Test 1: Create embedded script from ISO" -ForegroundColor Yellow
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
if (-not (Test-Path $tempDir)) {
    New-Item -Path $tempDir -ItemType Directory -Force | Out-Null
}

# Remove old artifacts if exist
if (Test-Path $embeddedScript) {
    Remove-Item $embeddedScript -Force
}
if (Test-Path $outputIso) {
    Remove-Item $outputIso -Force
}

Write-Host "Source ISO: $sourceIsoPath"
Write-Host "DataFolder: $dataFolderPath"
Write-Host "Embedded script: $embeddedScript"
Write-Host ""

# CRITICAL: Copy base script first, then embed into the copy
Write-Host "Copying base script..." -ForegroundColor Cyan
Copy-Item $MakeIsoPath $embeddedScript -Force

# Embed ISO into the copy
Write-Host "Embedding ISO into script copy..." -ForegroundColor Cyan
$embedResult = & pwsh -File $embeddedScript -EmbedIso $sourceIsoPath 2>&1
Write-Host $embedResult

if (-not (Test-Path $embeddedScript)) {
    Write-Host "ERROR: Embedded script was not created" -ForegroundColor Red
    exit 1
}

$scriptSize = (Get-Item $embeddedScript).Length
Write-Host "Embedded script created: $scriptSize bytes" -ForegroundColor Green
Write-Host "Test 1: PASS" -ForegroundColor Green

# ==============================================================================
# Test 2: Run embedded script without parameters
# ==============================================================================

Write-Host ""
Write-Host "Test 2: Run embedded script without parameters" -ForegroundColor Yellow
Write-Host "-" * 80

# Create a test directory with data files
$testDataDir = Join-Path $tempDir "test_embedded_data"
if (Test-Path $testDataDir) {
    Remove-Item $testDataDir -Recurse -Force
}
New-Item -Path $testDataDir -ItemType Directory -Force | Out-Null

# Copy test data files
Copy-Item "$dataFolderPath\readme.txt" $testDataDir
Copy-Item "$dataFolderPath\test.txt" $testDataDir

Write-Host "Test data directory: $testDataDir"
Write-Host "Running embedded script from test directory..." -ForegroundColor Cyan

# Run embedded script from the test data directory (simulating user running from their folder)
# Use -NoWait to prevent hanging on user input
Push-Location $testDataDir
try {
    $runResult = & pwsh -File $embeddedScript -NoWait 2>&1
    Write-Host $runResult
} finally {
    Pop-Location
}

# Check ISO was created in parent folder
$parentPath = Split-Path $testDataDir -Parent
$expectedIsoPath = Join-Path $parentPath "test_embedded_data.iso"

if (-not (Test-Path $expectedIsoPath)) {
    Write-Host "ERROR: ISO was not created at expected location: $expectedIsoPath" -ForegroundColor Red
    Write-Host "Looking for ISO in parent folder..." -ForegroundColor Yellow
    Get-ChildItem $parentPath -Filter "*.iso" | ForEach-Object { Write-Host "  Found: $($_.FullName)" }
    exit 1
}

# Move to expected output location for consistency
if ($expectedIsoPath -ne $outputIso) {
    Move-Item $expectedIsoPath $outputIso -Force
}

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

# Check for boot file (from embedded ISO) - case insensitive (ISO 9660 uppercases names)
if ($isoContents -notmatch "FREEDOS.*\.IMG") {
    Write-Host "ERROR: Boot file (freedos_144.img) not found in ISO" -ForegroundColor Red
    exit 1
}
Write-Host "Found: FREEDOS_144.IMG (from embedded ISO)"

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
# The script name in ISO 9660 will be uppercase with .PS1 extension
$scriptNameForCheck = Split-Path $embeddedScript -Leaf
$scriptNameUpper = ($scriptNameForCheck -replace '\.ps1$', '.PS1').ToUpper()
if ($isoContents -match [regex]::Escape($scriptNameUpper)) {
    Write-Host "ERROR: Script file ($scriptName) should NOT be in ISO" -ForegroundColor Red
    Write-Host "Found in ISO: $scriptNameUpper" -ForegroundColor Red
    exit 1
}
Write-Host "Verified: Script itself is NOT in ISO (self-exclusion works)"

Write-Host "Test 3: PASS" -ForegroundColor Green

# ==============================================================================
# Test 4: Verify ISO is bootable
# ==============================================================================

Write-Host ""
Write-Host "Test 4: Verify ISO is bootable" -ForegroundColor Yellow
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

# ==============================================================================
# Cleanup
# ==============================================================================

if (-not $KeepOutput) {
    Write-Host ""
    Write-Host "Cleaning up..." -ForegroundColor Cyan
    
    if (Test-Path $embeddedScript) {
        Remove-Item $embeddedScript -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $outputIso) {
        Remove-Item $outputIso -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path $testDataDir) {
        Remove-Item $testDataDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    
    # Also clean up any generated ISOs in parent folder
    Get-ChildItem -Path $tempDir -Filter "*.iso" -ErrorAction SilentlyContinue | Remove-Item -Force
}

# ==============================================================================
# Summary
# ==============================================================================

Write-Host ""
Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "Test Summary" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host ""

if ($testExitCode -eq 0) {
    Write-Host "All tests PASSED" -ForegroundColor Green
} else {
    Write-Host "Boot test FAILED" -ForegroundColor Red
}

exit $testExitCode