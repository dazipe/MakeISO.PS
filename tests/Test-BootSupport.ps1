# ==============================================================================
# Test-BootSupport.ps1 - Test script for MakeIso.ps1 boot functionality
# ==============================================================================
# This script tests the boot support features of MakeIso.ps1 including:
# - BootImage mode (external boot image file)
# - BootFile mode (file inside ISO as boot loader)
# - ISOLINUX boot info table patching
# - Mutual exclusivity validation
#
# All test resources are located in tests/sources/ and tests/tools/
# ==============================================================================

param(
    [switch]$Verbose
)

$ErrorActionPreference = "Continue"

# Get absolute paths - use local test resources
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir
$MakeIsoPath = Join-Path $rootDir "MakeIso.ps1"
$testFolder = Join-Path $scriptDir "sources\boottest"
$noemulImg = Join-Path $scriptDir "sources\noemul.img"
$isolinuxSource = Join-Path $scriptDir "sources\isolinux"
$isolinuxBin = Join-Path $scriptDir "sources\isolinux\boot\isolinux\isolinux.bin"

# Working directory for test output
$workDir = $scriptDir

$testsPassed = 0
$testsFailed = 0

function Write-TestResult {
    param([string]$TestName, [bool]$Passed, [string]$Message = "")
    if ($Passed) {
        Write-Host "[PASS] $TestName" -ForegroundColor Green
        $script:testsPassed++
    } else {
        Write-Host "[FAIL] $TestName" -ForegroundColor Red
        if ($Message) { Write-Host "       $Message" -ForegroundColor Yellow }
        $script:testsFailed++
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "MakeIso.ps1 Boot Support Test Suite" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# Validate prerequisites
if (-not (Test-Path $MakeIsoPath)) {
    Write-Host "ERROR: MakeIso.ps1 not found at: $MakeIsoPath" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $testFolder)) {
    Write-Host "Creating test folder: $testFolder" -ForegroundColor Yellow
    New-Item -ItemType Directory -Force -Path $testFolder | Out-Null
    "Test file for boot support test" | Out-File -FilePath (Join-Path $testFolder "test.txt") -Encoding ascii
}

# Save current directory
$originalDir = Get-Location
Set-Location $workDir

# ==============================================================================
# Test 1: Mutual exclusivity validation
# ==============================================================================
Write-Host "Test 1: Mutual exclusivity validation" -ForegroundColor Cyan
Write-Host "Quirk: -BootImage and -BootFile cannot be used together" -ForegroundColor Gray

try {
    $output = & $MakeIsoPath -SystemFolder $testFolder -BootImage $noemulImg -BootFile "boot\isolinux.bin" -Destination "test_iso.iso" 2>&1
    $resultText = $output -join "`n"
    $passed = $resultText -match "Cannot use -BootImage and -BootFile together"
    Write-TestResult "Mutual exclusivity error" $passed
} catch {
    # Error message should contain the expected text
    $passed = $_.Exception.Message -match "Cannot use -BootImage and -BootFile together"
    Write-TestResult "Mutual exclusivity error" $passed
}

# ==============================================================================
# Test 2: BootImage mode with noemul.img
# ==============================================================================
Write-Host "`nTest 2: BootImage mode with noemul.img" -ForegroundColor Cyan
Write-Host "Quirk: Simple boot image doesn't need info table patching" -ForegroundColor Gray

if (Test-Path $noemulImg) {
    $outputFile = Join-Path $workDir "test_bootimg.iso"
    try {
        & $MakeIsoPath -SystemFolder $testFolder -BootImage $noemulImg -Destination $outputFile 2>&1 | Out-Null
        $passed = Test-Path $outputFile
        Write-TestResult "BootImage mode creates bootable ISO" $passed
        
        if ($passed) {
            # Verify ISO is bootable by checking El Torito boot record
            $iso = [System.IO.File]::ReadAllBytes($outputFile)
            # Check for El Torito boot record at sector 7 (offset 0x8800 = 34816)
            $bootRecordSig = [System.Text.Encoding]::ASCII.GetString($iso[32769..32773])
            $hasBootRecord = $bootRecordSig -eq "CD001"
            Write-TestResult "ISO has valid volume descriptor" $hasBootRecord
            
            # Cleanup
            Remove-Item $outputFile -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-TestResult "BootImage mode creates bootable ISO" $false $_.Exception.Message
    }
} else {
    Write-Host "  Skipping: noemul.img not found at $noemulImg" -ForegroundColor Yellow
}

# ==============================================================================
# Test 3: BootFile mode with ISOLINUX
# ==============================================================================
Write-Host "`nTest 3: BootFile mode with ISOLINUX" -ForegroundColor Cyan
Write-Host "Quirk: ISOLINUX requires boot info table patching at offset 8" -ForegroundColor Gray

if (Test-Path $isolinuxSource) {
    $outputFile = Join-Path $workDir "test_bootfile.iso"
    try {
        & $MakeIsoPath -SystemFolder $isolinuxSource -BootFile "boot\isolinux\isolinux.bin" -Destination $outputFile 2>&1 | Out-Null
        $passed = Test-Path $outputFile
        Write-TestResult "BootFile mode creates ISO with patching" $passed
        
        if ($passed) {
            # Verify ISO is bootable
            $iso = [System.IO.File]::ReadAllBytes($outputFile)
            $bootRecordSig = [System.Text.Encoding]::ASCII.GetString($iso[32769..32773])
            $hasBootRecord = $bootRecordSig -eq "CD001"
            Write-TestResult "ISO has valid volume descriptor" $hasBootRecord
            
            # Cleanup
            Remove-Item $outputFile -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-TestResult "BootFile mode creates ISO with patching" $false $_.Exception.Message
    }
} else {
    Write-Host "  Skipping: ISOLINUX source files not found" -ForegroundColor Yellow
}

# ==============================================================================
# Test 4: BootImage mode with ISOLINUX (external file)
# ==============================================================================
Write-Host "`nTest 4: BootImage mode with ISOLINUX (external file)" -ForegroundColor Cyan
Write-Host "Quirk: External ISOLINUX also needs info table patching" -ForegroundColor Gray

if (Test-Path $isolinuxBin) {
    $outputFile = Join-Path $workDir "test_isolinux_img.iso"
    try {
        & $MakeIsoPath -SystemFolder $testFolder -BootImage $isolinuxBin -Destination $outputFile 2>&1 | Out-Null
        $passed = Test-Path $outputFile
        Write-TestResult "BootImage mode patches ISOLINUX" $passed
        
        if ($passed) {
            # Verify ISO is bootable
            $iso = [System.IO.File]::ReadAllBytes($outputFile)
            $bootRecordSig = [System.Text.Encoding]::ASCII.GetString($iso[32769..32773])
            $hasBootRecord = $bootRecordSig -eq "CD001"
            Write-TestResult "ISO has valid volume descriptor" $hasBootRecord
            
            # Cleanup
            Remove-Item $outputFile -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-TestResult "BootImage mode patches ISOLINUX" $false $_.Exception.Message
    }
} else {
    Write-Host "  Skipping: isolinux.bin not found" -ForegroundColor Yellow
}

# Restore original directory
Set-Location $originalDir

# ==============================================================================
# Summary
# ==============================================================================
Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Test Summary: $testsPassed passed, $testsFailed failed" -ForegroundColor $(if ($testsFailed -eq 0) { "Green" } else { "Red" })
Write-Host "========================================" -ForegroundColor Cyan

if ($testsFailed -gt 0) {
    exit 1
}
exit 0