# ==============================================================================
# Run-AllTests.ps1 - Run all functional tests for MakeIso.ps1
# ==============================================================================
# This script runs all tests and provides a summary of results.
# ==============================================================================

param(
    [switch]$KeepOutput,
    [switch]$Verbose
)

$ErrorActionPreference = "Continue"

# Get script directory
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "MakeIso.ps1 - Functional Test Suite" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host ""

# Test results
$tests = @()
$passed = 0
$failed = 0

# ==============================================================================
# Test 1: FreeDOS Boot Test (with SystemFolder and BootImage)
# ==============================================================================
Write-Host "Running Test 1: FreeDOS Boot Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "FreeDOS Boot"
    Script = "Test-FreeDOS-SystemFolder.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-FreeDOS-SystemFolder.ps1") -Timeout 15 -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 1: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 1: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 2: ISOLINUX Boot Test (with SystemFolder)
# ==============================================================================
Write-Host "Running Test 2: ISOLINUX Boot Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "ISOLINUX Boot"
    Script = "Test-ISOLINUX-SystemFolder.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-ISOLINUX-SystemFolder.ps1") -Timeout 15 -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 2: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 2: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 3: FreeDOS BootFile Test (boot image inside system folder)
# ==============================================================================
Write-Host "Running Test 3: FreeDOS BootFile Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "FreeDOS BootFile"
    Script = "Test-FreeDOS-BootFile.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-FreeDOS-BootFile.ps1") -Timeout 15 -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 3: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 3: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 4: Joliet Extension Test
# ==============================================================================
Write-Host "Running Test 4: Joliet Extension Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "Joliet Extension"
    Script = "Test-Joliet.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-Joliet.ps1") -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 4: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 4: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 5: Rock Ridge Extension Test
# ==============================================================================
Write-Host "Running Test 5: Rock Ridge Extension Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "Rock Ridge Extension"
    Script = "Test-RockRidge.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-RockRidge.ps1") -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 5: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 5: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 6: Boot Support Test
# ==============================================================================
Write-Host "Running Test 6: Boot Support Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "Boot Support"
    Script = "Test-BootSupport.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-BootSupport.ps1") 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 6: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 6: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 7: Merge Folders Test
# ==============================================================================
Write-Host "Running Test 7: Merge Folders Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "Merge Folders"
    Script = "Test-MergeFolders.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-MergeFolders.ps1") 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 7: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 7: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 8: Embedded ISO Test
# ==============================================================================
Write-Host "Running Test 8: Embedded ISO Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "Embedded ISO"
    Script = "Test-EmbeddedIso.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-EmbeddedIso.ps1") -Timeout 15 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 8: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 8: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 9: FreeDOS SourceIso Test
# ==============================================================================
Write-Host "Running Test 9: FreeDOS SourceIso Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "FreeDOS SourceIso"
    Script = "Test-FreeDOS-SourceIso.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-FreeDOS-SourceIso.ps1") -Timeout 15 -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 9: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 9: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 10: ISOLINUX SourceIso Test
# ==============================================================================
Write-Host "Running Test 10: ISOLINUX SourceIso Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "ISOLINUX SourceIso"
    Script = "Test-ISOLINUX-SourceIso.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-ISOLINUX-SourceIso.ps1") -Timeout 15 -KeepOutput:$KeepOutput 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 10: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 10: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Test 11: Companion ISO Auto-Detection Test
# ==============================================================================
Write-Host "Running Test 11: Companion ISO Auto-Detection Test..." -ForegroundColor Yellow
Write-Host "-" * 80

$testResult = @{
    Name = "Companion ISO"
    Script = "Test-CompanionIso.ps1"
    Passed = $false
    Duration = $null
}

$startTime = Get-Date
try {
    $result = & pwsh -File (Join-Path $scriptDir "Test-CompanionIso.ps1") -Timeout 15 2>&1
    $exitCode = $LASTEXITCODE
    $testResult.Passed = ($exitCode -eq 0)
} catch {
    Write-Host "ERROR: $_" -ForegroundColor Red
    $testResult.Passed = $false
}
$testResult.Duration = (Get-Date) - $startTime

if ($testResult.Passed) {
    Write-Host "Test 11: PASS" -ForegroundColor Green
    $passed++
} else {
    Write-Host "Test 11: FAIL" -ForegroundColor Red
    $failed++
}
$tests += $testResult
Write-Host ""

# ==============================================================================
# Summary
# ==============================================================================
Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host "Test Summary" -ForegroundColor Cyan
Write-Host "=" * 80 -ForegroundColor Cyan
Write-Host ""

foreach ($test in $tests) {
    $status = if ($test.Passed) { "PASS" } else { "FAIL" }
    $color = if ($test.Passed) { "Green" } else { "Red" }
    $duration = $test.Duration.ToString("mm\:ss")
    Write-Host "  $($test.Name): " -NoNewline
    Write-Host $status -ForegroundColor $color -NoNewline
    Write-Host " ($duration)"
}

Write-Host ""
Write-Host "-" * 80
Write-Host "Total: $passed passed, $failed failed" -ForegroundColor $(if ($failed -eq 0) { "Green" } else { "Red" })
Write-Host "=" * 80 -ForegroundColor Cyan

# Exit with error code if any tests failed
if ($failed -gt 0) {
    exit 1
}
exit 0