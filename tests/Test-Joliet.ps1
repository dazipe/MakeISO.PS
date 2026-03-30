# ==============================================================================
# Test-Joliet.ps1 - Test Joliet extension support
# ==============================================================================
# This script tests that MakeIso.ps1 correctly creates ISO with Joliet extension.
# Joliet allows:
# - Unicode characters (UCS-2)
# - Long filenames (up to 64 characters)
# - Lowercase and spaces in filenames
#
# Test Process:
# 1. Create ISO from tests/sources/joliet/ with Joliet enabled
# 2. Use isoinfo to verify Joliet directory structure
# 3. Verify lowercase filenames are preserved
# 4. Verify spaces in filenames are preserved
# ==============================================================================

param(
    [switch]$KeepOutput,
    [switch]$Verbose
)

$ErrorActionPreference = "Stop"

# ==============================================================================
# Helper Functions
# ==============================================================================

function Write-TestHeader {
    param([string]$TestName)
    Write-Host "=" * 80 -ForegroundColor Cyan
    Write-Host "Test: $TestName" -ForegroundColor Cyan
    Write-Host "=" * 80 -ForegroundColor Cyan
}

function Write-TestFooter {
    param([bool]$Passed, [string]$Reason = "")
    if ($Passed) {
        Write-Host "Result: PASS" -ForegroundColor Green
    } else {
        Write-Host "Result: FAIL" -ForegroundColor Red
        if ($Reason) {
            Write-Host "Reason: $Reason" -ForegroundColor Yellow
        }
    }
    Write-Host "=" * 80 -ForegroundColor Cyan
    Write-Host ""
}

# ==============================================================================
# Main Test
# ==============================================================================

# Get absolute paths - use local test resources
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir
$MakeIsoPath = Join-Path $rootDir "MakeIso.ps1"
$sourceFolder = Join-Path $scriptDir "sources\joliet"
$outputIso = Join-Path $scriptDir "test_joliet.iso"
$toolsPath = Join-Path $scriptDir "tools"
$isoinfoPath = Join-Path $toolsPath "isoinfo.exe"

Write-TestHeader "Joliet Extension Test"

# Validate prerequisites
if (-not (Test-Path $MakeIsoPath)) {
    Write-Host "ERROR: MakeIso.ps1 not found at: $MakeIsoPath" -ForegroundColor Red
    Write-TestFooter $false "MakeIso.ps1 not found"
    exit 1
}

if (-not (Test-Path $sourceFolder)) {
    Write-Host "ERROR: Source folder not found: $sourceFolder" -ForegroundColor Red
    Write-TestFooter $false "Source folder not found"
    exit 1
}

if (-not (Test-Path $isoinfoPath)) {
    Write-Host "ERROR: isoinfo.exe not found at: $isoinfoPath" -ForegroundColor Red
    Write-TestFooter $false "isoinfo.exe not found"
    exit 1
}

Write-Host "Source: $sourceFolder"
Write-Host "Destination: $outputIso"
Write-Host ""

# ==============================================================================
# Step 1: Create ISO with Joliet extension
# ==============================================================================
Write-Host "Creating ISO with Joliet extension..." -ForegroundColor Cyan

# Remove old ISO if exists
if (Test-Path $outputIso) {
    Remove-Item $outputIso -Force
}

# Run MakeIso (Joliet is enabled by default)
& $MakeIsoPath -SystemFolder $sourceFolder -Destination $outputIso 2>&1 | ForEach-Object { Write-Host $_ }

# Check if ISO was created
if (-not (Test-Path $outputIso)) {
    Write-Host "ERROR: ISO file was not created: $outputIso" -ForegroundColor Red
    Write-TestFooter $false "ISO file not created"
    exit 1
}

$isoSize = (Get-Item $outputIso).Length
Write-Host "ISO created: $isoSize bytes" -ForegroundColor Green
Write-Host ""

# ==============================================================================
# Step 2: Verify Joliet directory structure using isoinfo
# ==============================================================================
Write-Host "Verifying Joliet directory structure..." -ForegroundColor Cyan

# Get Joliet directory listing
$jolietOutput = & $isoinfoPath -J -l -i $outputIso 2>&1

if ($Verbose) {
    Write-Host "Joliet directory listing:" -ForegroundColor Gray
    Write-Host $jolietOutput -ForegroundColor Gray
}

# Expected files in Joliet format (just filenames, isoinfo lists directories separately)
$expectedFiles = @(
    "lowercase.txt",
    "file with spaces.txt",
    "UPPERCASE.TXT",
    "nested file.txt"  # Listed separately in subfolder directory
)

$allFound = $true
$missingFiles = @()

Write-Host "Checking for expected files:"
foreach ($file in $expectedFiles) {
    # isoinfo lists files in directory listings
    $found = $jolietOutput -match [regex]::Escape($file)
    
    if ($found) {
        Write-Host "  - '$file': FOUND" -ForegroundColor Green
    } else {
        Write-Host "  - '$file': NOT FOUND" -ForegroundColor Red
        $missingFiles += $file
        $allFound = $false
    }
}

Write-Host ""

# ==============================================================================
# Step 3: Verify lowercase preservation
# ==============================================================================
Write-Host "Verifying lowercase preservation..." -ForegroundColor Cyan

# Check that lowercase.txt appears as lowercase (not LOWERCASE.TXT or lowercase.txt;1)
$lowercasePreserved = $jolietOutput -match "lowercase\.txt" -and $jolietOutput -notmatch "lowercase\.txt;1"

if ($lowercasePreserved) {
    Write-Host "  Lowercase filename preserved: YES" -ForegroundColor Green
} else {
    Write-Host "  Lowercase filename preserved: NO" -ForegroundColor Red
    $allFound = $false
}

Write-Host ""

# ==============================================================================
# Step 4: Verify spaces in filenames
# ==============================================================================
Write-Host "Verifying spaces in filenames..." -ForegroundColor Cyan

# Check that "file with spaces.txt" appears with spaces (not converted to underscores)
$spacesPreserved = $jolietOutput -match "file with spaces\.txt"

if ($spacesPreserved) {
    Write-Host "  Spaces in filename preserved: YES" -ForegroundColor Green
} else {
    Write-Host "  Spaces in filename preserved: NO" -ForegroundColor Red
    $allFound = $false
}

Write-Host ""

# ==============================================================================
# Step 5: Report result
# ==============================================================================
if ($allFound) {
    Write-TestFooter $true
    $exitCode = 0
} else {
    $reasons = @()
    if ($missingFiles.Count -gt 0) {
        $reasons += "Missing files: $($missingFiles -join ', ')"
    }
    if (-not $lowercasePreserved) {
        $reasons += "Lowercase not preserved"
    }
    if (-not $spacesPreserved) {
        $reasons += "Spaces not preserved"
    }
    Write-TestFooter $false ($reasons -join "; ")
    $exitCode = 1
}

# ==============================================================================
# Cleanup
# ==============================================================================
if (-not $KeepOutput) {
    if (Test-Path $outputIso) { Remove-Item $outputIso -Force }
    Write-Host "Cleaned up temporary files"
} else {
    Write-Host "Keeping output files:"
    Write-Host "  ISO: $outputIso"
}

exit $exitCode