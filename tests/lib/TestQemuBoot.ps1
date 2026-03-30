# ==============================================================================
# TestQemuBoot.ps1 - QEMU Boot Test with Timeout
# ==============================================================================
# Tests ISO boot in QEMU with automatic timeout to prevent hanging
# Usage: .\TestQemuBoot.ps1 -IsoPath "output.iso" [-Timeout 10] [-BootMode "cdrom|ide|scsi"]
# ==============================================================================

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$IsoPath,
    
    [int]$Timeout = 10,
    
    # Boot mode: cdrom (default), ide, scsi - different ways to attach ISO
    [ValidateSet("cdrom", "ide", "scsi")]
    [string]$BootMode = "cdrom"
)

# QEMU installation path
$qemuPath = "C:\Program Files\qemu\qemu-system-x86_64.exe"

# Validate QEMU exists
if (-not (Test-Path $qemuPath)) {
    Write-Error "QEMU not found at: $qemuPath"
    Write-Host "Please install QEMU from https://www.qemu.org/download/"
    exit 1
}

# Validate ISO exists
if (-not (Test-Path $IsoPath)) {
    Write-Error "ISO not found: $IsoPath"
    exit 1
}

$isoFullPath = (Resolve-Path $IsoPath).Path
Write-Host "Testing ISO boot: $isoFullPath"
Write-Host "Timeout: $Timeout seconds"
Write-Host "Boot mode: $BootMode"
Write-Host ""

# Build QEMU arguments based on boot mode
$qemuArgs = @(
    "-m", "128M",
    "-boot", "d",
    "-nographic",
    "-no-reboot"
)

switch ($BootMode) {
    "cdrom" {
        # Standard CD-ROM attachment
        $qemuArgs += @("-cdrom", $isoFullPath)
    }
    "ide" {
        # IDE attachment with explicit media type
        $qemuArgs += @("-drive", "file=$isoFullPath,media=cdrom,if=ide")
    }
    "scsi" {
        # SCSI attachment (requires SCSI controller)
        $qemuArgs += @("-device", "virtio-scsi-pci")
        $qemuArgs += @("-drive", "file=$isoFullPath,media=cdrom,if=scsi")
    }
}

Write-Host "Starting QEMU..."
Write-Host "Command: $qemuPath $($qemuArgs -join ' ')"
Write-Host "----------------------------------------"
Write-Host ""

# Use .NET Process class
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $qemuPath
$psi.Arguments = $qemuArgs -join ' '
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $false

$process = New-Object System.Diagnostics.Process
$process.StartInfo = $psi

# Start the process
$process.Start() | Out-Null

# Wait for exit with timeout
$exited = $process.WaitForExit($Timeout * 1000)

if (-not $exited) {
    Write-Host ""
    Write-Host "----------------------------------------" -ForegroundColor Yellow
    Write-Host "QEMU did not exit within $Timeout seconds" -ForegroundColor Yellow
    Write-Host "Killing QEMU process..." -ForegroundColor Yellow
    
    try {
        # Try graceful kill first
        $process.Kill()
        # Wait for process to fully terminate
        $process.WaitForExit(3000) | Out-Null
    } catch {
        Write-Host "Warning: Error killing process: $_" -ForegroundColor Yellow
    }
    
    # Verify process is dead
    if (-not $process.HasExited) {
        Write-Host "Force killing with taskkill..." -ForegroundColor Yellow
        taskkill /F /PID $process.Id 2>$null
        Start-Sleep -Milliseconds 500
    }
    
    Write-Host "QEMU process terminated after timeout" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Boot test completed (timeout - this is expected for bootable ISOs)"
} else {
    Write-Host ""
    Write-Host "----------------------------------------"
    Write-Host "QEMU exited with code: $($process.ExitCode)" -ForegroundColor $(if ($process.ExitCode -eq 0) { "Green" } else { "Red" })
}

$process.Dispose()
Write-Host ""
Write-Host "Test completed"