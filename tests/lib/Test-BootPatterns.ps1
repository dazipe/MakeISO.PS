# ==============================================================================
# Test-BootPatterns.ps1 - Shared boot pattern testing library
# ==============================================================================
# This library provides functions to test ISO boot patterns in QEMU.
# It is called by prepare scripts after creating the ISO.
# ==============================================================================

param(
    [Parameter(Mandatory = $true)]
    [string]$IsoPath,
    
    [Parameter(Mandatory = $true)]
    [ValidateSet("FreeDOS", "ISOLINUX", "TinyCore")]
    [string]$BootType,
    
    [int]$Timeout = 15,
    
    [ValidateSet("cdrom", "ide", "scsi")]
    [string]$BootMode = "cdrom",
    
    [switch]$KeepOutput,
    
    [string]$OutputLog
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
# Boot Pattern Definitions
# ==============================================================================

function Get-BootPatterns {
    param([string]$BootType)
    
    switch ($BootType) {
        "FreeDOS" {
            return @{
                Success = @(
                    @{ Pattern = "FreeDOS"; Description = "FreeDOS kernel loaded" },
                    @{ Pattern = "SHSUCDX Installed"; Description = "SHSUCDX installed successfully" },
                    @{ Pattern = "D:\s+OEMCD001"; Description = "CD-ROM drive D: assigned to OEMCD001" }
                )
                Failure = @(
                    @{ Pattern = "No drives assigned"; Description = "SHSUCDX failed to assign drives" },
                    @{ Pattern = "Cannot open client CD-ROM device driver"; Description = "CD-ROM driver failed to load" },
                    @{ Pattern = "Need more drive letters"; Description = "Not enough drive letters available" }
                )
            }
        }
        "ISOLINUX" {
            return @{
                Success = @(
                    @{ Pattern = "ISOLINUX"; Description = "ISOLINUX bootloader loaded" },
                    @{ Pattern = "boot:"; Description = "Boot prompt available" }
                )
                Failure = @(
                    @{ Pattern = "Missing operating system"; Description = "Boot sector not found" },
                    @{ Pattern = "Invalid boot sector"; Description = "Invalid boot sector" }
                )
            }
        }
        "TinyCore" {
            return @{
                Success = @(
                    @{ Pattern = "ISOLINUX"; Description = "ISOLINUX bootloader loaded" },
                    @{ Pattern = "TinyCore"; Description = "TinyCore boot menu displayed" }
                )
                Failure = @(
                    @{ Pattern = "Missing operating system"; Description = "Boot sector not found" },
                    @{ Pattern = "Invalid boot sector"; Description = "Invalid boot sector" }
                )
            }
        }
        default {
            throw "Unknown boot type: $BootType"
        }
    }
}

# ==============================================================================
# Main Test Logic
# ==============================================================================

# Get script directory for TestQemuBoot.ps1
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TestQemuBootPath = Join-Path $scriptDir "TestQemuBoot.ps1"

# Validate ISO exists
if (-not (Test-Path $IsoPath)) {
    Write-Error "ISO not found: $IsoPath"
    exit 1
}

# Set default output log
if (-not $OutputLog) {
    $OutputLog = [System.IO.Path]::ChangeExtension($IsoPath, ".log")
}

# Get boot patterns
$patterns = Get-BootPatterns -BootType $BootType

Write-TestHeader "$BootType Boot Test"
Write-Host "ISO: $IsoPath"
Write-Host "Boot Type: $BootType"
Write-Host "Timeout: $Timeout seconds"
Write-Host "Boot Mode: $BootMode"
Write-Host ""

# ==============================================================================
# Step 1: Run QEMU boot test
# ==============================================================================
Write-Host "Starting QEMU boot test..." -ForegroundColor Cyan
Write-Host "-" * 80

# Run TestQemuBoot.ps1
$qemuArgs = @(
    "-IsoPath", $IsoPath,
    "-Timeout", $Timeout,
    "-BootMode", $BootMode
)

& pwsh -File $TestQemuBootPath @qemuArgs 2>&1 | Tee-Object -FilePath $OutputLog

Write-Host "-" * 80

# ==============================================================================
# Step 2: Verify expected patterns from log file
# ==============================================================================
Write-Host ""
Write-Host "Verifying boot patterns..." -ForegroundColor Cyan

$allFound = $true
$hasFailure = $false
$logContent = Get-Content $OutputLog -Raw -ErrorAction SilentlyContinue

Write-Host "Success patterns:"
foreach ($p in $patterns.Success) {
    $found = $logContent -match $p.Pattern
    $status = if ($found) { "FOUND" } else { "NOT FOUND" }
    $color = if ($found) { "Green" } else { "Red" }
    
    Write-Host "  - `"$($p.Pattern)`" ($($p.Description)): $status" -ForegroundColor $color
    
    if (-not $found) {
        $allFound = $false
    }
}

Write-Host ""
Write-Host "Failure patterns (should NOT appear):"
foreach ($p in $patterns.Failure) {
    $found = $logContent -match $p.Pattern
    $status = if ($found) { "FOUND (FAILURE)" } else { "NOT FOUND (OK)" }
    $color = if ($found) { "Red" } else { "Green" }
    
    Write-Host "  - `"$($p.Pattern)`" ($($p.Description)): $status" -ForegroundColor $color
    
    if ($found) {
        $hasFailure = $true
    }
}

Write-Host ""

# ==============================================================================
# Step 3: Report result
# ==============================================================================
if ($allFound -and -not $hasFailure) {
    Write-TestFooter $true
    $exitCode = 0
} elseif ($hasFailure) {
    $foundFailures = $patterns.Failure | Where-Object { $logContent -match $_.Pattern } | ForEach-Object { $_.Description }
    Write-TestFooter $false "Failure detected: $($foundFailures -join '; ')"
    $exitCode = 1
} else {
    $missingPatterns = $patterns.Success | Where-Object { $logContent -notmatch $_.Pattern } | ForEach-Object { $_.Pattern }
    Write-TestFooter $false "Missing patterns: $($missingPatterns -join ', ')"
    $exitCode = 1
}

# ==============================================================================
# Cleanup
# ==============================================================================
if (-not $KeepOutput) {
    if (Test-Path $OutputLog) { 
        Remove-Item $OutputLog -Force -ErrorAction SilentlyContinue
    }
    Write-Host "Cleaned up temporary files"
}

exit $exitCode