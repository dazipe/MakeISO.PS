# ==============================================================================
# UniversalBootTest.ps1 - Universal boot test library for ISO testing
# ==============================================================================
# This library provides functions to test ISO boot functionality for both
# folder-based and SourceIso-based ISO creation.
# ==============================================================================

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

function Test-ISOBoot {
    <#
    .SYNOPSIS
    Tests ISO boot in QEMU with configurable parameters
    
    .PARAMETER IsoPath
    Path to the ISO file to test
    
    .PARAMETER Timeout
    Timeout in seconds for QEMU boot
    
    .PARAMETER BootMode
    Boot mode: cdrom, ide, or scsi
    
    .PARAMETER ExpectedPatterns
    Array of regex patterns to match in QEMU output
    
    .PARAMETER UnexpectedPatterns
    Array of regex patterns that should NOT appear in QEMU output
    
    .PARAMETER Verbose
    Show verbose output
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$IsoPath,
        
        [int]$Timeout = 10,
        
        [ValidateSet("cdrom", "ide", "scsi")]
        [string]$BootMode = "cdrom",
        
        [string[]]$ExpectedPatterns = @(),
        
        [string[]]$UnexpectedPatterns = @(),
        
        [switch]$Verbose
    )
    
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    $TestQemuBootPath = Join-Path $scriptDir "TestQemuBoot.ps1"
    
    # Validate ISO exists
    if (-not (Test-Path $IsoPath)) {
        return @{ Success = $false; Reason = "ISO not found: $IsoPath" }
    }
    
    # QEMU path
    $qemuPath = "C:\Program Files\qemu\qemu-system-x86_64.exe"
    if (-not (Test-Path $qemuPath)) {
        return @{ Success = $false; Reason = "QEMU not found at: $qemuPath" }
    }
    
    $isoFullPath = (Resolve-Path $IsoPath).Path
    
    # Build QEMU arguments
    $qemuArgs = @(
        "-m", "128M",
        "-boot", "d",
        "-nographic",
        "-no-reboot"
    )
    
    switch ($BootMode) {
        "cdrom" {
            $qemuArgs += @("-cdrom", $isoFullPath)
        }
        "ide" {
            $qemuArgs += @("-drive", "file=$isoFullPath,media=cdrom,if=ide")
        }
        "scsi" {
            $qemuArgs += @("-device", "virtio-scsi-pci")
            $qemuArgs += @("-drive", "file=$isoFullPath,media=cdrom,if=scsi")
        }
    }
    
    if ($Verbose) {
        Write-Host "Starting QEMU..."
        Write-Host "Command: $qemuPath $($qemuArgs -join ' ')"
    }
    
    # Run QEMU with timeout
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $qemuPath
    $psi.Arguments = $qemuArgs -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    
    $output = ""
    try {
        $process.Start() | Out-Null
        
        # Read output asynchronously
        $outputBuilder = New-Object System.Text.StringBuilder
        $outputJob = Start-Job -ScriptBlock {
            param($processId)
            $p = Get-Process -Id $processId -ErrorAction SilentlyContinue
            if ($p) {
                $p.StandardOutput.ReadToEnd()
            }
        } -ArgumentList $process.Id
        
        # Wait for exit with timeout
        $exited = $process.WaitForExit($Timeout * 1000)
        
        if (-not $exited) {
            $process.Kill()
            $process.WaitForExit(3000) | Out-Null
        }
        
        # Get output
        $output = $process.StandardOutput.ReadToEnd()
        $errorOutput = $process.StandardError.ReadToEnd()
        
    } catch {
        $output = "Error running QEMU: $_"
    } finally {
        if (-not $process.HasExited) {
            try { $process.Kill() } catch { }
        }
    }
    
    # Check expected patterns
    $missingPatterns = @()
    foreach ($pattern in $ExpectedPatterns) {
        if ($output -notmatch $pattern) {
            $missingPatterns += $pattern
        }
    }
    
    # Check unexpected patterns
    $foundUnexpected = @()
    foreach ($pattern in $UnexpectedPatterns) {
        if ($output -match $pattern) {
            $foundUnexpected += $pattern
        }
    }
    
    $success = ($missingPatterns.Count -eq 0) -and ($foundUnexpected.Count -eq 0)
    
    $result = @{
        Success = $success
        Output = $output
        MissingPatterns = $missingPatterns
        FoundUnexpected = $foundUnexpected
    }
    
    if (-not $success) {
        if ($missingPatterns.Count -gt 0) {
            $result.Reason = "Missing patterns: $($missingPatterns -join ', ')"
        }
        if ($foundUnexpected.Count -gt 0) {
            $result.Reason = "Found unexpected patterns: $($foundUnexpected -join ', ')"
        }
    }
    
    return $result
}

function Test-ISOStructure {
    <#
    .SYNOPSIS
    Tests ISO structure using isoinfo.exe
    
    .PARAMETER IsoPath
    Path to the ISO file to test
    
    .PARAMETER ExpectedFiles
    Array of file paths expected to be in the ISO (case-insensitive)
    
    .PARAMETER ExpectedDirectories
    Array of directory paths expected to be in the ISO (case-insensitive)
    
    .PARAMETER MaxSizeMB
    Maximum expected ISO size in MB (optional)
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$IsoPath,
        
        [string[]]$ExpectedFiles = @(),
        
        [string[]]$ExpectedDirectories = @(),
        
        [double]$MaxSizeMB = 0,
        
        [switch]$Verbose
    )
    
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    $testsDir = Split-Path -Parent $scriptDir
    $isoinfoPath = Join-Path $testsDir "tools\isoinfo.exe"
    
    # Validate ISO exists
    if (-not (Test-Path $IsoPath)) {
        return @{ Success = $false; Reason = "ISO not found: $IsoPath" }
    }
    
    $isoSize = (Get-Item $IsoPath).Length
    $isoSizeMB = $isoSize / 1MB
    
    $result = @{
        Success = $true
        Size = $isoSize
        SizeMB = $isoSizeMB
        MissingFiles = @()
        MissingDirectories = @()
    }
    
    # Check size
    if ($MaxSizeMB -gt 0 -and $isoSizeMB -gt $MaxSizeMB) {
        $result.Success = $false
        $result.Reason = "ISO size ($([math]::Round($isoSizeMB, 2)) MB) exceeds maximum ($MaxSizeMB MB)"
        return $result
    }
    
    # Check structure with isoinfo
    if (Test-Path $isoinfoPath) {
        $isoinfoOutput = & $isoinfoPath -l -i $IsoPath 2>&1
        $isoinfoOutput = $isoinfoOutput -join "`n"
        
        foreach ($file in $ExpectedFiles) {
            # isoinfo shows files with leading slash
            $searchPath = $file
            if (-not $searchPath.StartsWith("/")) {
                $searchPath = "/" + $searchPath
            }
            if ($isoinfoOutput -notmatch [regex]::Escape($searchPath)) {
                $result.MissingFiles += $file
            }
        }
        
        foreach ($dir in $ExpectedDirectories) {
            $searchPath = $dir
            if (-not $searchPath.StartsWith("/")) {
                $searchPath = "/" + $searchPath
            }
            # Directories in isoinfo end with semicolon or are shown as directory entries
            if ($isoinfoOutput -notmatch [regex]::Escape($searchPath)) {
                $result.MissingDirectories += $dir
            }
        }
        
        if ($result.MissingFiles.Count -gt 0) {
            $result.Success = $false
            $result.Reason = "Missing files: $($result.MissingFiles -join ', ')"
        }
        if ($result.MissingDirectories.Count -gt 0) {
            $result.Success = $false
            if ($result.Reason) {
                $result.Reason += "; Missing directories: $($result.MissingDirectories -join ', ')"
            } else {
                $result.Reason = "Missing directories: $($result.MissingDirectories -join ', ')"
            }
        }
    }
    
    return $result
}

function New-TestISO {
    <#
    .SYNOPSIS
    Creates a test ISO using MakeIso.ps1
    
    .PARAMETER MakeIsoPath
    Path to MakeIso.ps1
    
    .PARAMETER OutputPath
    Path for output ISO
    
    .PARAMETER SystemFolder
    System folder path (for folder-based creation)
    
    .PARAMETER SourceIso
    Source ISO path (for SourceIso-based creation)
    
    .PARAMETER DataFolder
    Data folder to merge (optional)
    
    .PARAMETER BootImage
    Boot image path (optional)
    
    .PARAMETER BootFile
    Boot file path inside ISO (optional)
    
    .PARAMETER VolumeName
    Volume name (optional)
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$MakeIsoPath,
        
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,
        
        [string]$SystemFolder,
        
        [string]$SourceIso,
        
        [string]$DataFolder,
        
        [string]$BootImage,
        
        [string]$BootFile,
        
        [string]$VolumeName,
        
        [switch]$Verbose
    )
    
    # Build arguments
    $args = @()
    
    if ($SourceIso) {
        $args += @("-SourceIso", $SourceIso)
    }
    
    if ($SystemFolder) {
        $args += @("-SystemFolder", $SystemFolder)
    }
    
    if ($DataFolder) {
        $args += @("-DataFolder", $DataFolder)
    }
    
    if ($BootImage) {
        $args += @("-BootImage", $BootImage)
    }
    
    if ($BootFile) {
        $args += @("-BootFile", $BootFile)
    }
    
    $args += @("-Destination", $OutputPath)
    
    if ($VolumeName) {
        $args += @("-VolumeName", $VolumeName)
    }
    
    if ($Verbose) {
        Write-Host "Creating ISO..."
        Write-Host "Command: $MakeIsoPath $($args -join ' ')"
    }
    
    # Remove old ISO if exists
    if (Test-Path $OutputPath) {
        Remove-Item $OutputPath -Force
    }
    
    # Run MakeIso.ps1
    $output = & $MakeIsoPath @args 2>&1
    $exitCode = $LASTEXITCODE
    
    return @{
        Success = ($exitCode -eq 0)
        ExitCode = $exitCode
        Output = $output -join "`n"
        IsoPath = $OutputPath
    }
}

function Test-FreeDOSBootPatterns {
    <#
    .SYNOPSIS
    Returns expected boot patterns for FreeDOS
    #>
    return @(
        "FreeDOS",
        "KERNEL",
        "OEMCD001"
    )
}

function Test-ISOLINUXBootPatterns {
    <#
    .SYNOPSIS
    Returns expected boot patterns for ISOLINUX
    #>
    return @(
        "ISOLINUX"
    )
}

function Test-TinyCoreBootPatterns {
    <#
    .SYNOPSIS
    Returns expected boot patterns for TinyCore
    #>
    return @(
        "ISOLINUX",
        "TinyCore"
    )
}