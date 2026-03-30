# ==============================================================================
# MakeIso.ps1 - PowerShell ISO Creator with Joliet, Rock Ridge & El Torito
# ==============================================================================
# Creates bootable ISO images from folders or modifies existing ISOs.
#
# Features:
#   - ISO 9660 Level 1 (8.3) and Level 2 (31 char) filenames
#   - Joliet extension (Unicode filenames, preserves case)
#   - Rock Ridge extension (POSIX attributes for Linux)
#   - El Torito boot support (ISOLINUX, FreeDOS, floppy emulation)
#   - SourceIso mode: modify existing ISOs while preserving boot config
#   - Embedded ISO: embed ISO into script for portable distribution (max 700MB)
#   - Companion ISO: auto-detect MakeIso*.iso in script directory
#
# Author: Danila P Zinovyev
# License: Free for any use (personal, commercial, educational, etc.)
# Warranty: NONE - Use at your own risk. No warranty expressed or implied.
#
# Notes:
#   - Embedded ISOs not recommended above 700MB (memory/performance impact)
#   - Companion ISO: name file "MakeIso.iso" or "MakeIso_*.iso" (e.g., MakeIso_FreeDOS.iso)
#
# Examples:
#   ./MakeIso.ps1                                    # Use companion ISO or embedded
#   ./MakeIso.ps1 -SourceIso boot.iso -DataFolder ./data -Destination out.iso
#   ./MakeIso.ps1 -SystemFolder ./boot -DataFolder ./data -Destination out.iso
#   ./MakeIso.ps1 -EmbedIso boot.iso                 # Embed ISO into script copy
# ==============================================================================

[CmdletBinding(DefaultParameterSetName = 'Create')]
param(
    [Parameter(ParameterSetName = 'Create')]
    [string]$SystemFolder,                    # System folder with bootable files
    
    [Parameter(ParameterSetName = 'Create')]
    [string]$DataFolder,                      # Optional data folder to merge into ISO
    
    [Parameter(ParameterSetName = 'Create')]
    [switch]$PreferData,                      # On collision, prefer DataFolder over SystemFolder
    
    [Parameter(ParameterSetName = 'Create')]
    [string]$Destination,                     # Output ISO path (default: parent folder)
    
    [Parameter(ParameterSetName = 'Create')]
    [string]$VolumeName = "ISO",              # Volume label (max 32 chars)
    
    [Parameter(ParameterSetName = 'Create')]
    [string]$BootImage,                       # Optional external boot image path
    
    [Parameter(ParameterSetName = 'Create')]
    [string]$BootFile,                        # Optional: File inside ISO to use as boot loader (e.g., boot\isolinux\isolinux.bin)
    
    [Parameter(ParameterSetName = 'Create')]
    [ValidateSet("Auto", "None", "Floppy144", "Floppy288", "Floppy12")]
    [string]$BootEmulation = "Auto",          # Boot emulation mode: Auto (detect by size), None (no-emulation), Floppy144 (1.44MB), Floppy288 (2.88MB), Floppy12 (1.2MB)
    
    [Parameter(ParameterSetName = 'Create')]
    [switch]$NoJoliet,                        # Disable Joliet extension
    
    [Parameter(ParameterSetName = 'Create')]
    [switch]$NoRockRidge,                     # Disable Rock Ridge extension (POSIX attributes)
    
    [Parameter(ParameterSetName = 'Create')]
    [switch]$Level1,                          # Use ISO 9660 Level 1 (8.3 filenames) instead of Level 2 (31 chars)
    
    [Parameter(ParameterSetName = 'Create')]
    [switch]$NoSystem,                       # Ignore system folder (create non-bootable ISO from data only)
    
    [Parameter(ParameterSetName = 'Create')]
    [string]$SourceIso,                       # Source ISO to modify (hybrid mode: preserves existing file locations)
    
    [Parameter(ParameterSetName = 'Create')]
    [switch]$NoWait,                          # Don't wait for user input after completion (for automated scripts)
    
    [Parameter(ParameterSetName = 'EmbedIso', Mandatory = $true)]
    [string]$EmbedIso                         # Embed ISO file into this script (updates in place)
)
# ==============================================================================
# Embed ISO Mode Handler - Must be before any other processing
# ==============================================================================
if ($EmbedIso) {
    # Validate ISO file exists
    if (-not (Test-Path $EmbedIso)) {
        Write-Error "ISO file not found: $EmbedIso"
        exit 1
    }
    
    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }
    
    if (-not $scriptPath) {
        Write-Error "Cannot determine script path"
        exit 1
    }
    
    Write-Host "Embedding ISO: $EmbedIso"
    Write-Host "Updating script in place: $scriptPath"
    
    # Get ISO file size
    $isoFileInfo = Get-Item $EmbedIso
    $isoSize = $isoFileInfo.Length
    Write-Host "ISO size: $isoSize bytes"
    
    # Use __DATA__ marker approach for memory efficiency
    # The compressed base64 data is appended after the script with a __DATA__ marker
    # This allows streaming extraction without loading entire script into memory
    
    # Step 1: Compress ISO to temp file
    $tempCompressed = Join-Path $env:TEMP "MakeIso_Compress_$(Get-Random).gz"
    try {
        $fileStream = [System.IO.File]::OpenRead($EmbedIso)
        $gzipStream = New-Object System.IO.Compression.GzipStream(
            [System.IO.File]::Create($tempCompressed),
            [System.IO.Compression.CompressionMode]::Compress
        )
        $buffer = New-Object byte[] 81920  # 80KB buffer
        $bytesRead = 0
        while (($bytesRead = $fileStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $gzipStream.Write($buffer, 0, $bytesRead)
        }
        $gzipStream.Close()
        $fileStream.Close()
        
        # Force garbage collection
        [GC]::Collect()
        
        # Step 2: Read script and remove any existing embedded data section
        $scriptContent = [System.IO.File]::ReadAllText($scriptPath)
        
        # Remove existing marker and everything after it
        # Build marker dynamically to avoid matching this code itself
        $markerPrefix = "# <EMBEDDED_ISO_DATA"
        $markerSuffix = "7F3A9B2C>"
        $marker = "$markerPrefix" + "_" + "$markerSuffix"
        $dataMarkerIndex = $scriptContent.IndexOf("`n$marker`n")
        if ($dataMarkerIndex -ge 0) {
            $scriptContent = $scriptContent.Substring(0, $dataMarkerIndex)
        }
        
        # Also remove any trailing marker without newlines
        $dataMarkerIndex = $scriptContent.IndexOf($marker)
        if ($dataMarkerIndex -ge 0) {
            $scriptContent = $scriptContent.Substring(0, $dataMarkerIndex)
        }
        
        # Ensure script ends with newline
        if (-not $scriptContent.EndsWith("`n")) {
            $scriptContent += "`n"
        }
        
        Write-Host "Script size: $($scriptContent.Length) characters"
        
        # Step 3: Stream compressed data, convert to base64, and write directly
        # This avoids loading entire compressed file into memory (supports >2GB)
        $compressedInfo = Get-Item $tempCompressed
        Write-Host "Compressed size: $($compressedInfo.Length) bytes"
        
        # Step 4: Write new script with __DATA__ marker and base64 data
        # Use StreamWriter for proper encoding
        $outputStream = [System.IO.File]::Create($scriptPath)
        $writer = New-Object System.IO.StreamWriter($outputStream, [System.Text.Encoding]::UTF8)
        
        # Write script content
        $writer.Write($scriptContent)
        
        # Write exit statement so PowerShell stops parsing before the data
        $writer.Write("exit 0`n")
        
        # Write unique marker as a comment so PowerShell parser ignores it
        # Build marker dynamically to avoid matching code above
        $markerPrefix = "# <EMBEDDED_ISO_DATA"
        $markerSuffix = "7F3A9B2C>"
        $marker = "$markerPrefix" + "_" + "$markerSuffix"
        $writer.Write("$marker`n")
        
        # Stream read compressed file and convert to base64 in chunks
        # Use 3MB chunks (divisible by 3 for clean base64 encoding)
        $chunkSize = 3 * 1024 * 1024  # 3MB
        $compressedStream = [System.IO.File]::OpenRead($tempCompressed)
        $chunkBuffer = New-Object byte[] $chunkSize
        $base64LineLength = 1000  # Characters per line
        $base64Buffer = New-Object System.Text.StringBuilder
        
        try {
            while (($bytesRead = $compressedStream.Read($chunkBuffer, 0, $chunkSize)) -gt 0) {
                # Convert this chunk to base64
                if ($bytesRead -lt $chunkSize) {
                    # Last chunk - only convert actual bytes
                    $actualBytes = New-Object byte[] $bytesRead
                    [Array]::Copy($chunkBuffer, $actualBytes, $bytesRead)
                    $chunkBase64 = [Convert]::ToBase64String($actualBytes)
                } else {
                    $chunkBase64 = [Convert]::ToBase64String($chunkBuffer)
                }
                
                # Write base64 as comment lines
                for ($i = 0; $i -lt $chunkBase64.Length; $i += $base64LineLength) {
                    $lineEnd = [Math]::Min($i + $base64LineLength, $chunkBase64.Length)
                    $writer.WriteLine("# " + $chunkBase64.Substring($i, $lineEnd - $i))
                }
                
                # Force GC after each chunk to keep memory low
                [GC]::Collect()
            }
        } finally {
            $compressedStream.Close()
        }
        
        $writer.Flush()
        $writer.Close()
        
        # Force garbage collection
        [GC]::Collect()
        
        Write-Host "Successfully embedded ISO into: $scriptPath"
        Write-Host "Total file size: $((Get-Item $scriptPath).Length) bytes"
        exit 0
    } finally {
        # Clean up temp file
        if (Test-Path $tempCompressed) {
            Remove-Item $tempCompressed -Force -ErrorAction SilentlyContinue
        }
    }
}

# ==============================================================================
# Embedded ISO (__DATA__ marker approach)
# ==============================================================================
# When -EmbedIso is used, the compressed base64 data is appended after __DATA__
# This allows streaming extraction without loading entire script into memory.
# ==============================================================================

function Test-EmbeddedIso {
    # Check if __DATA__ marker exists in the script file
    # This is memory-efficient - we only scan for the marker, not load all data
    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }
    if (-not $scriptPath) {
        return $false
    }
    
    try {
        # Open file and scan for __DATA__ marker
        $fs = [System.IO.File]::OpenRead($scriptPath)
        $reader = New-Object System.IO.StreamReader($fs)
        
        $found = $false
        while (-not $reader.EndOfStream) {
            $line = $reader.ReadLine()
            # Build marker dynamically to avoid matching code
            $markerPrefix = "# <EMBEDDED_ISO_DATA"
            $markerSuffix = "7F3A9B2C>"
            $marker = "$markerPrefix" + "_" + "$markerSuffix"
            if ($line -eq $marker) {
                $found = $true
                break
            }
        }
        
        $reader.Close()
        $fs.Close()
        return $found
    } catch {
        return $false
    }
}

function Expand-EmbeddedIso {
    param([string]$TargetPath)
    
    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }
    if (-not $scriptPath) {
        Write-Error "Cannot determine script path"
        return $null
    }
    
    try {
        Write-Host "Extracting embedded ISO from: $scriptPath"
        
        # Open script file and find __DATA__ marker
        $fs = [System.IO.File]::OpenRead($scriptPath)
        $reader = New-Object System.IO.StreamReader($fs)
        
        # Scan for marker (build dynamically to avoid matching code)
        $markerPrefix = "# <EMBEDDED_ISO_DATA"
        $markerSuffix = "7F3A9B2C>"
        $marker = "$markerPrefix" + "_" + "$markerSuffix"
        $dataOffset = -1
        while (-not $reader.EndOfStream) {
            $line = $reader.ReadLine()
            if ($line -eq $marker) {
                # Found marker - position is right after it
                $dataOffset = $fs.Position
                break
            }
        }
        
        if ($dataOffset -lt 0) {
            $reader.Close()
            $fs.Close()
            Write-Error "No __DATA__ marker found in script"
            return $null
        }
        
        Write-Host "Found __DATA__ marker at position: $dataOffset"
        
        # Read base64 data line by line and decode in chunks
        # This avoids loading the entire base64 string into memory
        $tempCompressed = Join-Path $env:TEMP "MakeIso_Decompress_$(Get-Random).gz"
        $outFile = [System.IO.File]::Create($tempCompressed)
        
        $lineCount = 0
        $totalBase64Chars = 0
        
        while (-not $reader.EndOfStream) {
            $line = $reader.ReadLine()
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            
            # Strip comment prefix if present (base64 data is stored as comments)
            if ($line.StartsWith("# ")) {
                $line = $line.Substring(2)
            }
            
            # Decode this chunk of base64
            try {
                $bytes = [Convert]::FromBase64String($line)
                $outFile.Write($bytes, 0, $bytes.Length)
                $totalBase64Chars += $line.Length
                $lineCount++
                
                # Periodically force GC to keep memory low (every 100 lines with 1000-char lines)
                if ($lineCount % 100 -eq 0) {
                    [GC]::Collect()
                }
            } catch {
                # Skip invalid lines (might be trailing whitespace, etc.)
                continue
            }
        }
        
        $outFile.Close()
        $reader.Close()
        $fs.Close()
        
        Write-Host "Read $lineCount lines of base64 data ($totalBase64Chars characters)"
        
        # Now decompress the temp file to target
        Write-Host "Decompressing to: $TargetPath"
        
        $compressedStream = [System.IO.File]::OpenRead($tempCompressed)
        $gzipStream = New-Object System.IO.Compression.GzipStream(
            $compressedStream,
            [System.IO.Compression.CompressionMode]::Decompress
        )
        $outputStream = [System.IO.File]::Create($TargetPath)
        
        $buffer = New-Object byte[] 81920  # 80KB buffer
        $bytesRead = 0
        $totalBytes = 0
        
        while (($bytesRead = $gzipStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $outputStream.Write($buffer, 0, $bytesRead)
            $totalBytes += $bytesRead
        }
        
        $outputStream.Close()
        $gzipStream.Close()
        $compressedStream.Close()
        
        # Clean up temp file
        Remove-Item $tempCompressed -Force -ErrorAction SilentlyContinue
        
        # Force garbage collection
        [GC]::Collect()
        
        Write-Host "Extracted embedded ISO to: $TargetPath ($totalBytes bytes)"
        return $TargetPath
        
    } catch {
        Write-Error "Failed to extract embedded ISO: $_"
        if (Test-Path $TargetPath) {
            Remove-Item $TargetPath -Force -ErrorAction SilentlyContinue
        }
        return $null
    }
}

function Get-CompanionIso {
    <#
    .SYNOPSIS
    Finds a companion ISO file in the script's directory.
    
    .DESCRIPTION
    Looks for ISO files starting with "MakeIso" (case-insensitive) in the same
    directory as the script. Returns the full path if found, $null otherwise.
    
    .EXAMPLE
    $companionIso = Get-CompanionIso
    #>
    
    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        $scriptPath = $MyInvocation.MyCommand.Path
    }
    if (-not $scriptPath) {
        return $null
    }
    
    $scriptDir = Split-Path $scriptPath -Parent
    if (-not $scriptDir) {
        $scriptDir = "."
    }
    
    # Look for MakeIso*.iso files (case-insensitive)
    $companionIsos = Get-ChildItem -Path $scriptDir -Filter "MakeIso*.iso" -File -ErrorAction SilentlyContinue
    
    if ($companionIsos) {
        # Return the first match
        return $companionIsos[0].FullName
    }
    
    return $null
}

# ==============================================================================
# Validation and Default Behavior
# ==============================================================================

# Determine if we have an embedded ISO
$hasEmbeddedIso = Test-EmbeddedIso

# Handle embedded ISO mode - when no parameters specified and we have embedded ISO
if ($hasEmbeddedIso -and -not $SourceIso -and -not $SystemFolder) {
    # Extract embedded ISO to temp file and use as SourceIso
    Write-Host "Using embedded ISO as source"
    $fullTempPath = if (Test-Path $env:TEMP) { (Get-Item $env:TEMP).FullName } else { $env:TEMP }
    $embeddedIsoPath = Join-Path $fullTempPath "MakeIso_Embedded_$(Get-Random).iso"
    $extractedPath = Expand-EmbeddedIso -TargetPath $embeddedIsoPath
    if (-not $extractedPath) {
        Write-Error "Failed to extract embedded ISO"
        exit 1
    }
    $SourceIso = $extractedPath
    $useEmbeddedIso = $true
    
    # Default DataFolder to current folder if not specified
    if (-not $DataFolder) {
        $DataFolder = "."
        Write-Host "Using current folder as data source to merge with embedded ISO"
    }
} else {
    $useEmbeddedIso = $false
}

# Handle companion ISO mode - when no parameters specified, no embedded ISO, but companion ISO exists
$companionIsoPath = $null
if (-not $hasEmbeddedIso -and -not $SourceIso -and -not $SystemFolder) {
    $companionIsoPath = Get-CompanionIso
    if ($companionIsoPath) {
        Write-Host "Found companion ISO: $companionIsoPath"
        Write-Host "Using companion ISO as source"
        $SourceIso = $companionIsoPath
        $useCompanionIso = $true
        
        # Default DataFolder to current folder if not specified
        if (-not $DataFolder) {
            $DataFolder = "."
            Write-Host "Using current folder as data source to merge with companion ISO"
        }
    } else {
        $useCompanionIso = $false
    }
} else {
    $useCompanionIso = $false
}

# Handle -NoSystem switch
if ($NoSystem) {
    # -NoSystem: Ignore system folder entirely, use current folder as data
    if ($SystemFolder) {
        Write-Warning "-NoSystem specified, ignoring -SystemFolder parameter"
    }
    $SystemFolder = $null
    $DataFolder = if ($DataFolder) { $DataFolder } else { "." }
} elseif (-not $SystemFolder -and -not $SourceIso) {
    # No SystemFolder or SourceIso specified
    # Only default to current folder if not using SourceIso
    if (-not $DataFolder) {
        Write-Warning "No system folder or source ISO specified."
        Write-Warning "Creating non-bootable ISO from current folder."
        $DataFolder = "."
    }
}

# Validate SystemFolder exists (if specified)
if ($SystemFolder -and -not (Test-Path $SystemFolder -PathType Container)) {
    Write-Error "SystemFolder path does not exist or is not a directory: $SystemFolder"
    exit 1
}

# Validate DataFolder if specified
if ($DataFolder -and -not (Test-Path $DataFolder -PathType Container)) {
    Write-Error "DataFolder path does not exist or is not a directory: $DataFolder"
    exit 1
}

# Validate mutual exclusivity of BootImage and BootFile
if ($BootImage -and $BootFile) {
    Write-Error "Cannot use -BootImage and -BootFile together. Choose one."
    exit 1
}

# Validate boot image if specified
if ($BootImage -and -not (Test-Path $BootImage)) {
    Write-Error "Boot image not found: $BootImage"
    exit 1
}

# Validate volume name length
if ($VolumeName.Length -gt 32) {
    Write-Warning "Volume name truncated to 32 characters"
    $VolumeName = $VolumeName.Substring(0, 32)
}

# ==============================================================================
# Embedded ISO Placeholder
# ==============================================================================
# This section is just a marker - the actual embedded ISO data is in the
# Get-EmbeddedIso function above. When -EmbedIso is used, that function
# gets updated with the base64-encoded compressed ISO data.
# ==============================================================================

# ------------------------------------------------------------------------------
# Configuration Constants
# ------------------------------------------------------------------------------
$SectorSize = 2048
$SystemAreaSectors = 16

# ------------------------------------------------------------------------------
# Helper Functions
# ------------------------------------------------------------------------------

function Write-BE16 {
    param([int16]$Value)
    $bytes = [BitConverter]::GetBytes([int16]$Value)
    [Array]::Reverse($bytes)
    $script:bw.Write($bytes)
}

function Write-LE16 {
    param([int16]$Value)
    $script:bw.Write([int16]$Value)
}

function Write-LE32 {
    param([uint32]$Value)
    $script:bw.Write([uint32]$Value)
}

function Write-BE32 {
    param([uint32]$Value)
    $bytes = [BitConverter]::GetBytes([uint32]$Value)
    [Array]::Reverse($bytes)
    $script:bw.Write($bytes)
}

function Write-BothEndian32 {
    param([uint32]$Value)
    Write-LE32 $Value
    Write-BE32 $Value
}

function Write-BothEndian16 {
    param([int16]$Value)
    Write-LE16 $Value
    Write-BE16 $Value
}

function Pad-Sector {
    $remainder = $script:isoFileStream.Position % $SectorSize
    if ($remainder -gt 0) {
        $script:bw.Write((New-Object byte[] ($SectorSize - $remainder)))
    }
}

function Get-ISODate {
    param($DateTime = (Get-Date))
    # ISO 9660 Recording date and time format (7 bytes):
    # BP 1: Years since 1900
    # BP 2: Month (1-12)
    # BP 3: Day (1-31)
    # BP 4: Hour (0-23)
    # BP 5: Minute (0-59)
    # BP 6: Second (0-59)
    # BP 7: Timezone offset (number of 15-min intervals from GMT, -48 to +52)
    $offset = [int]$DateTime.Offset.TotalMinutes
    if ($offset -lt 0) { $offset = 256 + $offset }
    return [byte[]]@(
        [byte]($DateTime.Year - 1900),  # Years since 1900
        [byte]$DateTime.Month,
        [byte]$DateTime.Day,
        [byte]$DateTime.Hour,
        [byte]$DateTime.Minute,
        [byte]$DateTime.Second,
        [byte]$offset
    )
}

# ------------------------------------------------------------------------------
# Rock Ridge / SUSP Helper Functions
# ------------------------------------------------------------------------------
# Rock Ridge is an extension to ISO 9660 that provides POSIX-style file system
# features. It uses the System Use field in directory records.
#
# SUSP (System Use Sharing Protocol) allows multiple extensions to coexist.
# Each SUSP record has:
#   BP 1-2: Signature (2 bytes, e.g., 'SP', 'NM', 'PX', 'TF')
#   BP 3:   Length (1 byte, total record length including header)
#   BP 4:   Version (1 byte, always 1)
#   BP 5+:  Extension-specific data

function New-SUSPSPRecord {
    # SP (System Use Sharing Protocol) Record - IEEE P1281
    # Indicates that SUSP is in use and specifies the offset to the first SUSP record
    # Format (based on mkisofs output):
    #   BP 1:   'S' (0x53)
    #   BP 2:   'P' (0x50)
    #   BP 3:   Length (7)
    #   BP 4:   Version (1)
    #   BP 5:   Check byte 1 (0xBE)
    #   BP 6:   Check byte 2 (0xEF)
    #   BP 7:   Skip length (0)
    return [byte[]]@(
        [byte]0x53,  # 'S'
        [byte]0x50,  # 'P'
        [byte]7,     # Length
        [byte]1,     # Version
        [byte]0xBE,  # Check byte 1
        [byte]0xEF,  # Check byte 2
        [byte]0      # Skip length
    )
}

function New-SUSPCERecord {
    param(
        [uint32]$BlockLocation,
        [uint32]$Offset,
        [uint32]$Length
    )
    # CE (Continuation Area) Record - IEEE P1281
    # Points to a continuation area for large extensions
    # Format:
    #   BP 1:   'C' (0x43)
    #   BP 2:   'E' (0x45)
    #   BP 3:   Length (28)
    #   BP 4:   Version (1)
    #   BP 5-8: Block location (little-endian)
    #   BP 9-12: Block location (big-endian)
    #   BP 13-16: Offset (little-endian)
    #   BP 17-20: Offset (big-endian)
    #   BP 21-24: Length (little-endian)
    #   BP 25-28: Length (big-endian)
    $bytes = [byte[]]@(
        [byte]0x43,  # 'C'
        [byte]0x45,  # 'E'
        [byte]28,    # Length
        [byte]1      # Version
    )
    # Block location (both-endian: LE + BE)
    $bytes += [BitConverter]::GetBytes([int32]$BlockLocation)  # Little-endian
    $bytes += [byte](($BlockLocation -shr 24) -band 0xFF)      # Big-endian byte 0
    $bytes += [byte](($BlockLocation -shr 16) -band 0xFF)      # Big-endian byte 1
    $bytes += [byte](($BlockLocation -shr 8) -band 0xFF)       # Big-endian byte 2
    $bytes += [byte]($BlockLocation -band 0xFF)                # Big-endian byte 3
    # Offset (both-endian: LE + BE)
    $bytes += [BitConverter]::GetBytes([int32]$Offset)         # Little-endian
    $bytes += [byte](($Offset -shr 24) -band 0xFF)             # Big-endian byte 0
    $bytes += [byte](($Offset -shr 16) -band 0xFF)             # Big-endian byte 1
    $bytes += [byte](($Offset -shr 8) -band 0xFF)              # Big-endian byte 2
    $bytes += [byte]($Offset -band 0xFF)                       # Big-endian byte 3
    # Length (both-endian: LE + BE)
    $bytes += [BitConverter]::GetBytes([int32]$Length)         # Little-endian
    $bytes += [byte](($Length -shr 24) -band 0xFF)             # Big-endian byte 0
    $bytes += [byte](($Length -shr 16) -band 0xFF)             # Big-endian byte 1
    $bytes += [byte](($Length -shr 8) -band 0xFF)              # Big-endian byte 2
    $bytes += [byte]($Length -band 0xFF)                       # Big-endian byte 3
    return $bytes
}

function New-RockRidgeNMRecord {
    param(
        [string]$Name,
        [bool]$IsContinuation = $false,
        [int]$MaxNameLen = 250  # Maximum name length (default 250, but may be limited by record size)
    )
    # NM (Alternate Name) Record - IEEE P1282
    # Stores the full Unix filename (up to 255 bytes per record)
    # Format:
    #   BP 1:   'N' (0x4E)
    #   BP 2:   'M' (0x4D)
    #   BP 3:   Length (5 + name_length)
    #   BP 4:   Version (1)
    #   BP 5:   Flags (0x00 = normal, 0x01 = continuation, 0x02 = continues, 0x01|0x02 = middle)
    #   BP 6+:  Name (UTF-8)
    
    # Convert name to UTF-8 bytes
    $nameBytes = [System.Text.Encoding]::UTF8.GetBytes($Name)
    
    # Limit to specified max name length (default 250, but may be less due to record size constraints)
    $effectiveMax = [Math]::Min($MaxNameLen, 250)
    if ($nameBytes.Length -gt $effectiveMax) {
        $nameBytes = $nameBytes[0..($effectiveMax - 1)]
    }
    
    $flags = 0x00
    if ($IsContinuation) { $flags = 0x01 }
    
    $bytes = [byte[]]@(
        [byte]0x4E,  # 'N'
        [byte]0x4D,  # 'M'
        [byte](5 + $nameBytes.Length),  # Length
        [byte]1,     # Version (always 1)
        [byte]$flags  # Flags
    )
    $bytes += $nameBytes
    return $bytes
}

function New-RockRidgePXRecord {
    param(
        [int]$Mode,      # POSIX mode (permissions + file type)
        [int]$Links = 1, # Number of links
        [int]$UID = 0,   # User ID
        [int]$GID = 0    # Group ID
    )
    # PX (POSIX attributes) Record - IEEE P1282
    # Stores POSIX file attributes
    # Format:
    #   BP 1:   'P' (0x50)
    #   BP 2:   'X' (0x58)
    #   BP 3:   Length (44)
    #   BP 4:   Flags (0)
    #   BP 5-12:   Mode (both-endian)
    #   BP 13-20:  Links (both-endian)
    #   BP 21-28:  UID (both-endian)
    #   BP 29-36:  GID (both-endian)
    #   BP 37-44:  Inode (both-endian, 0 = not specified)
    
    $bytes = [byte[]]@(
        [byte]0x50,  # 'P'
        [byte]0x58,  # 'X'
        [byte]44,    # Length
        [byte]1      # Version
    )
    
    # Mode (both-endian: 4 bytes little-endian + 4 bytes big-endian)
    $modeLE = [BitConverter]::GetBytes([int32]$Mode)
    $bytes += $modeLE
    $bytes += [byte[]]($modeLE[3], $modeLE[2], $modeLE[1], $modeLE[0])
    
    # Links (both-endian)
    $linksLE = [BitConverter]::GetBytes([int32]$Links)
    $bytes += $linksLE
    $bytes += [byte[]]($linksLE[3], $linksLE[2], $linksLE[1], $linksLE[0])
    
    # UID (both-endian)
    $uidLE = [BitConverter]::GetBytes([int32]$UID)
    $bytes += $uidLE
    $bytes += [byte[]]($uidLE[3], $uidLE[2], $uidLE[1], $uidLE[0])
    
    # GID (both-endian)
    $gidLE = [BitConverter]::GetBytes([int32]$GID)
    $bytes += $gidLE
    $bytes += [byte[]]($gidLE[3], $gidLE[2], $gidLE[1], $gidLE[0])
    
    # Inode (both-endian, set to 0)
    $bytes += [byte[]]@(0, 0, 0, 0, 0, 0, 0, 0)
    
    return $bytes
}

function New-RockRidgeTFRecord {
    param(
        $FileItem,           # FileInfo or DirectoryInfo object
        [bool]$IsDirectory = $false
    )
    # TF (Time Stamp) Record - IEEE P1282
    # Stores file timestamps
    # Format:
    #   BP 1:   'T' (0x54)
    #   BP 2:   'F' (0x46)
    #   BP 3:   Length (5 + timestamp_count * 7)
    #   BP 4:   Version (1)
    #   BP 5:   Flags (which timestamps are included)
    #   BP 6+:  Timestamps (7 bytes each: year-1900, month, day, hour, minute, second, timezone)
    
    # Flags: 0x01=creation, 0x02=modify, 0x04=access, 0x08=attributes, 0x10=backup, 0x20=expiration, 0x40=effective
    # We'll include modify (0x02) and access (0x04) times
    $flags = 0x02 -bor 0x04  # Modify + Access
    
    $bytes = [byte[]]@(
        [byte]0x54,  # 'T'
        [byte]0x46,  # 'F'
        [byte](5 + 14),  # Length: 5 header + 2 timestamps * 7 bytes = 19
        [byte]1,      # Version
        [byte]$flags
    )
    
    # Get timestamps - use current time if no FileItem (for SourceIso files)
    if ($FileItem) {
        $lastWriteTime = $FileItem.LastWriteTime
        $lastAccessTime = $FileItem.LastAccessTime
    } else {
        # Use current timestamp for files from SourceIso (no filesystem path)
        $now = Get-Date
        $lastWriteTime = $now
        $lastAccessTime = $now
    }
    
    # Timezone offset (signed 8-bit value, number of 15-minute intervals from GMT)
    # ISO 9660 spec: range is -56 to +56 (representing -14h to +14h in 15-min intervals)
    # Stored as two's complement for negative values
    $tzOffset = [int]($lastWriteTime.Offset.TotalMinutes / 15)
    if ($tzOffset -lt 0) { $tzOffset = 256 + $tzOffset }  # Convert to unsigned for storage
    
    # Modification time (7 bytes: year-1900, month, day, hour, minute, second, timezone)
    # Note: ISO 9660 year range is 1900-2155 (year-1900 must fit in a byte)
    # Clamp year to valid range to handle edge cases like 1601 (min file system date)
    $writeYear = [Math]::Max(1900, [Math]::Min(2155, $lastWriteTime.Year))
    $bytes += [byte[]]@(
        [byte]($writeYear - 1900),
        [byte]$lastWriteTime.Month,
        [byte]$lastWriteTime.Day,
        [byte]$lastWriteTime.Hour,
        [byte]$lastWriteTime.Minute,
        [byte]$lastWriteTime.Second,
        [byte]($tzOffset -band 0xFF)
    )
    
    # Access time (7 bytes)
    # Clamp year to valid range to handle edge cases like 1601 (min file system date)
    $tzOffsetAccess = [int]($lastAccessTime.Offset.TotalMinutes / 15)
    if ($tzOffsetAccess -lt 0) { $tzOffsetAccess = 256 + $tzOffsetAccess }  # Convert to unsigned for storage
    $accessYear = [Math]::Max(1900, [Math]::Min(2155, $lastAccessTime.Year))
    $bytes += [byte[]]@(
        [byte]($accessYear - 1900),
        [byte]$lastAccessTime.Month,
        [byte]$lastAccessTime.Day,
        [byte]$lastAccessTime.Hour,
        [byte]$lastAccessTime.Minute,
        [byte]$lastAccessTime.Second,
        [byte]($tzOffsetAccess -band 0xFF)
    )
    
    return $bytes
}

function New-RockRidgeERRecord {
    # ER (Extension Record) - IEEE P1281
    # Identifies the Rock Ridge extension
    # Format:
    #   BP 1:   'E' (0x45)
    #   BP 2:   'R' (0x52)
    #   BP 3:   Length
    #   BP 4:   Version (1)
    #   BP 5:   Extension identifier length
    #   BP 6:   Extension description length
    #   BP 7:   Extension source length
    #   BP 8+:  Extension identifier + description + source
    # Note: mkisofs prepends a 0x01 byte to the identifier (extension version)
    
    $extId = "RRIP_1991"
    # Note: mkisofs has leading 'A' in description and 'S' in source (quirk/bug in mkisofs)
    $extDesc = "ATHE ROCK RIDGE INTERCHANGE PROTOCOL PROVIDES SUPPORT FOR POSIX FILE SYSTEM SEMANTIC"
    $extSrc = "SPLEASE CONTACT DISC PUBLISHER FOR SPECIFICATION SOURCE.  SEE PUBLISHER IDENTIFIER IN PRIMARY VOLUME DESCRIPTOR FOR CONTACT INFORMATION"
    
    # Prepend extension version byte (0x01) to identifier, matching mkisofs behavior
    # mkisofs uses ID_len=10 with data = 0x01 + "RRIP_1991" (9 chars)
    $idBytes = [byte[]]@(0x01) + [System.Text.Encoding]::ASCII.GetBytes($extId)
    $descBytes = [System.Text.Encoding]::ASCII.GetBytes($extDesc)
    $srcBytes = [System.Text.Encoding]::ASCII.GetBytes($extSrc)
    
    $length = 7 + $idBytes.Length + $descBytes.Length + $srcBytes.Length + 1  # +1 for padding byte
    
    $bytes = [byte[]]@(
        [byte]0x45,  # 'E'
        [byte]0x52,  # 'R'
        [byte]$length,
        [byte]1,     # Version
        [byte]$idBytes.Length,
        [byte]$descBytes.Length,
        [byte]$srcBytes.Length
    )
    $bytes += $idBytes
    $bytes += $descBytes
    $bytes += $srcBytes
    
    # Add padding byte to match mkisofs behavior (length = 237, but sum = 236)
    $bytes += [byte]0
    
    return $bytes
}

function New-RockRidgeRRRecord {
    # RR (Rock Ridge Extension) Record - older format
    # Used for backward compatibility
    # Format:
    #   BP 1:   'R' (0x52)
    #   BP 2:   'R' (0x52)
    #   BP 3:   Length (5)
    #   BP 4:   Version (1)
    #   BP 5:   Flags (0)
    return [byte[]]@(
        [byte]0x52,  # 'R'
        [byte]0x52,  # 'R'
        [byte]5,     # Length
        [byte]1,     # Version
        [byte]0x89   # Flags: RRIP 1.10 + PX + TF + NM
    )
}

function Get-RockRidgeSystemUse {
    param(
        [string]$Name,
        [bool]$IsDirectory,
        $FileItem,
        [bool]$IncludeSP = $false,
        [int]$CESector = 0,
        [int]$CEOffset = 0,
        [int]$CELength = 0,
        [int]$MaxNameLen = 250,  # Maximum name length (default 250, but may be limited by record size)
        [int]$MaxAvailable = 255  # Maximum available space for System Use
    )
    # Build the complete System Use field for Rock Ridge
    # Returns byte array with all SUSP/Rock Ridge records
    # IMPORTANT: Must fit within MaxAvailable bytes (typically 255 - record header - filename)
    
    $suBytes = [byte[]]@()
    
    # Calculate fixed overhead to check if we have enough space
    # Fixed overhead: RR(5) + PX(44) + TF(19) = 68 bytes
    $fixedOverhead = 68
    if ($IncludeSP) { $fixedOverhead += 7 }   # SP record: 7 bytes
    if ($CESector -gt 0) { $fixedOverhead += 28 }  # CE record: 28 bytes
    
    # If we don't have enough space for the fixed overhead, we need to truncate
    # This is a degenerate case that shouldn't normally happen with reasonable filenames
    if ($MaxAvailable -lt $fixedOverhead) {
        # Not enough space - write what we can (partial records)
        # This is better than nothing but the Rock Ridge extension won't be complete
        
        # Try to write at least RR record (5 bytes) if we have space
        if ($MaxAvailable -ge 5) {
            $suBytes += New-RockRidgeRRRecord
        }
        # If we have more space, try to add NM with truncated name
        if ($MaxAvailable -ge 10) {
            $remainingForName = $MaxAvailable - 10  # 5 for RR + 5 for NM header
            $suBytes += New-RockRidgeNMRecord -Name $Name -MaxNameLen $remainingForName
        }
        return $suBytes
    }
    
    # Add SP record at the start (only for first directory entry)
    if ($IncludeSP) {
        $suBytes += New-SUSPSPRecord
    }
    
    # Add RR record (Rock Ridge extension indicator) for all entries
    # Flags: 0x89 = RRIP 1.10 + PX + TF records present
    $suBytes += New-RockRidgeRRRecord
    
    # Add NM (Alternate Name) record - limit name length to fit within record
    $suBytes += New-RockRidgeNMRecord -Name $Name -MaxNameLen $MaxNameLen
    
    # Add PX (POSIX attributes) record
    # Mode: 0x81ED for files (0100755 - regular file with rwxr-xr-x)
    # Mode: 0x41ED for directories (0040755 - directory with rwxr-xr-x)
    $mode = if ($IsDirectory) { 0x41ED } else { 0x81ED }
    $suBytes += New-RockRidgePXRecord -Mode $mode -Links 1 -UID 0 -GID 0
    
    # Add TF (Time Stamp) record
    # For SourceIso files (no FileItem), use current timestamp as default
    if ($FileItem) {
        $suBytes += New-RockRidgeTFRecord -FileItem $FileItem -IsDirectory $IsDirectory
    } else {
        # Use current timestamp for files from SourceIso (no filesystem path)
        $suBytes += New-RockRidgeTFRecord -FileItem $null -IsDirectory $IsDirectory
    }
    
    # Add CE (Continuation Entry) record if specified (for ER in root directory)
    if ($CESector -gt 0) {
        $suBytes += New-SUSPCERecord -BlockLocation $CESector -Offset $CEOffset -Length $CELength
    }
    
    return $suBytes
}

function Get-RockRidgeSystemUseLength {
    param(
        [string]$Name,
        [bool]$IsDirectory,
        [bool]$IncludeSP = $false,
        [bool]$IncludeCE = $false,
        [int]$MaxAvailable = 255  # Maximum available space for System Use
    )
    # Calculate the length of the System Use field for Rock Ridge
    # This is used for directory record size calculation
    # IMPORTANT: ISO 9660 directory records are limited to 255 bytes total
    # We must ensure the System Use field fits within the available space
    
    # Fixed overhead: RR(5) + PX(44) + TF(19) = 68 bytes
    $fixedOverhead = 68
    
    # SP record: 7 bytes (only for first entry)
    if ($IncludeSP) {
        $fixedOverhead += 7
    }
    
    # CE record: 28 bytes (only for root directory . entry, to point to ER)
    if ($IncludeCE) {
        $fixedOverhead += 28
    }
    
    # If MaxAvailable is less than fixed overhead, we can't fit all required records
    # In this case, return MaxAvailable (truncated System Use - this is a degenerate case)
    # This can happen with very long filenames where little space remains for System Use
    if ($MaxAvailable -lt $fixedOverhead) {
        # Return what's available - the actual System Use will be truncated
        # This is a fallback for extremely long filenames
        return $MaxAvailable
    }
    
    # Calculate available space for NM record
    # NM record: 5 + name length (UTF-8)
    $availableForName = $MaxAvailable - $fixedOverhead - 5  # 5 = NM header
    
    # Convert name to UTF-8 and limit to available space
    $nameBytes = [System.Text.Encoding]::UTF8.GetBytes($Name)
    $nameLen = [Math]::Min($nameBytes.Length, [Math]::Max(0, $availableForName))
    $nameLen = [Math]::Min($nameLen, 250)  # NM record max is 255 bytes total (250 for name)
    
    $length = $fixedOverhead + 5 + $nameLen
    
    return $length
}

# ==============================================================================
# Source ISO Reading Functions (Hybrid Mode)
# ==============================================================================
# These functions read metadata from an existing ISO image to enable
# streaming copy of files while preserving their original sector locations.

class SourceIsoFile {
    [string]$Name                    # Original filename
    [string]$Iso9660Name             # ISO 9660 mangled name
    [string]$JolietName              # Joliet name (if available)
    [string]$RockRidgeName           # Rock Ridge name (if available)
    [long]$Sector                    # Sector location in ISO (long for >2GB support)
    [long]$Length                    # File size in bytes (long for >2GB support)
    [int]$ParentIndex                # Parent directory index
    [hashtable]$RockRidge            # Rock Ridge attributes (mode, uid, gid, timestamps)
    [byte[]]$SystemUse               # Raw System Use data from directory record
}

class SourceIsoDirectory {
    [int]$Index                      # Directory index
    [int]$Level                      # Depth level
    [int]$ParentIndex                # Parent directory index
    [string]$Name                    # Original directory name
    [string]$Iso9660Name             # ISO 9660 mangled name
    [string]$JolietName              # Joliet name (if available)
    [string]$RockRidgeName           # Rock Ridge name (if available)
    [long]$Sector                    # Sector location in ISO (long for >2GB support)
    [long]$Size                      # Directory size in bytes (long for >2GB support)
    [System.Collections.Generic.List[SourceIsoDirectory]]$Children
    [System.Collections.Generic.List[SourceIsoFile]]$Files
    [hashtable]$RockRidge            # Rock Ridge attributes
    [byte[]]$SystemUse               # Raw System Use data from . entry
    
    SourceIsoDirectory() {
        $this.Children = [System.Collections.Generic.List[SourceIsoDirectory]]::new()
        $this.Files = [System.Collections.Generic.List[SourceIsoFile]]::new()
    }
}

class SourceIsoMetadata {
    [string]$VolumeId
    [int]$VolumeSize                 # Total sectors
    [int]$SectorSize = 2048
    
    # Primary Volume Descriptor
    [int]$PVDSector = 16
    [int]$RootDirSector
    [int]$RootDirSize
    [int]$PathTableLSector
    [int]$PathTableMSector
    [int]$PathTableSize
    
    # Supplementary Volume Descriptor (Joliet)
    [bool]$HasJoliet
    [int]$SVDSector
    [int]$JolietRootDirSector
    [int]$JolietRootDirSize
    [int]$JolietPathTableLSector
    [int]$JolietPathTableMSector
    [int]$JolietPathTableSize
    
    # El Torito Boot Record
    [bool]$HasBoot
    [int]$BootRecordSector
    [int]$BootCatalogSector
    [int]$BootImageSector
    [int]$BootImageSize
    [byte]$BootMediaType             # 0=no-emulation, 1=1.2MB, 2=1.44MB, 3=2.88MB, 4=HD
    [string]$BootFileName            # Boot file path in ISO (if BootFile mode)
    
    # Rock Ridge detection
    [bool]$HasRockRidge
    
    # Directory tree
    [SourceIsoDirectory]$RootDirectory
    
    # All directories flattened (for sector lookup)
    [System.Collections.Generic.List[SourceIsoDirectory]]$AllDirectories
    
    # File sector map (sector -> file path)
    [hashtable]$FileSectorMap
    
    SourceIsoMetadata() {
        $this.RootDirectory = [SourceIsoDirectory]::new()
        $this.AllDirectories = [System.Collections.Generic.List[SourceIsoDirectory]]::new()
        $this.FileSectorMap = @{}
    }
}

function Read-SourceIsoMetadata {
    param([string]$IsoPath)
    
    if (-not (Test-Path $IsoPath)) {
        Write-Error "Source ISO not found: $IsoPath"
        return $null
    }
    
    # Use FileStream for large file support (avoids 2GB limit of ReadAllBytes)
    $fileInfo = Get-Item $IsoPath
    $isoSize = $fileInfo.Length
    
    $metadata = [SourceIsoMetadata]::new()
    
    Write-Host "Reading source ISO metadata: $IsoPath"
    Write-Host "  ISO size: $isoSize bytes ($([Math]::Floor($isoSize / 2048)) sectors)"
    
    # Open file stream for reading sectors
    $fs = [System.IO.File]::OpenRead($IsoPath)
    $buffer = New-Object byte[] 2048  # Single sector buffer
    
    try {
        # Helper function to read a sector
        $readSector = {
            param([int]$sectorNum)
            $fs.Seek($sectorNum * 2048, 'Begin') | Out-Null
            $fs.Read($buffer, 0, 2048) | Out-Null
            return ,$buffer.Clone()
        }
        
        # Parse Primary Volume Descriptor (sector 16)
        $pvdOffset = 16 * 2048
        if ($isoSize -lt $pvdOffset + 2048) {
            Write-Error "ISO too small to contain Primary Volume Descriptor"
            return $null
        }
        
        $fs.Seek($pvdOffset, 'Begin') | Out-Null
        $fs.Read($buffer, 0, 2048) | Out-Null
        $pvdBytes = $buffer.Clone()
        
        $pvdType = $pvdBytes[0]
        $pvdId = [System.Text.Encoding]::ASCII.GetString($pvdBytes[1..5])
        if ($pvdType -ne 1 -or $pvdId -ne "CD001") {
            Write-Error "Invalid Primary Volume Descriptor signature"
            return $null
        }
        
        # Parse PVD fields
        # ISO 9660 both-endian format: 4 bytes little-endian followed by 4 bytes big-endian
        # We only need to read the little-endian part (first 4 bytes)
        $metadata.VolumeId = [System.Text.Encoding]::ASCII.GetString($pvdBytes[40..71]).Trim()
        $metadata.VolumeSize = [BitConverter]::ToUInt32($pvdBytes, 80)
        
        # Root directory record (at offset 156 in PVD, length 34 bytes)
        $rootRecordOffset = 156
        $metadata.RootDirSector = [BitConverter]::ToUInt32($pvdBytes, $rootRecordOffset + 2)
        $metadata.RootDirSize = [BitConverter]::ToUInt32($pvdBytes, $rootRecordOffset + 10)
        
        # Path table location
        $metadata.PathTableSize = [BitConverter]::ToUInt32($pvdBytes, 132)
        $metadata.PathTableLSector = [BitConverter]::ToUInt32($pvdBytes, 140)
        # PathTableMSector is big-endian, need to reverse bytes
        $ptMBytes = $pvdBytes[148..151]
        [Array]::Reverse($ptMBytes)
        $metadata.PathTableMSector = [BitConverter]::ToUInt32($ptMBytes, 0)
        
        Write-Host "  Volume ID: $($metadata.VolumeId)"
        Write-Host "  Volume size: $($metadata.VolumeSize) sectors"
        Write-Host "  Root directory: sector $($metadata.RootDirSector), size $($metadata.RootDirSize) bytes"
        
        # Scan for Supplementary Volume Descriptor (Joliet) and Boot Record
        $sector = 17
        while ($sector -lt 100) {
            $offset = $sector * 2048
            if ($offset + 2048 -gt $isoSize) { break }
            
            $fs.Seek($offset, 'Begin') | Out-Null
            $fs.Read($buffer, 0, 2048) | Out-Null
            $vdBytes = $buffer.Clone()
            
            $vdType = $vdBytes[0]
            $vdId = [System.Text.Encoding]::ASCII.GetString($vdBytes[1..5])
            
            if ($vdType -eq 255) {
                # Volume Descriptor Set Terminator
                break
            } elseif ($vdType -eq 0 -and $vdId -eq "CD001") {
                # Boot Record
                $metadata.HasBoot = $true
                $metadata.BootRecordSector = $sector
                
                # Parse El Torito boot catalog
                $bootCatalogSector = [BitConverter]::ToInt32($vdBytes, 71)
                $metadata.BootCatalogSector = $bootCatalogSector
                
                if ($bootCatalogSector -gt 0 -and $bootCatalogSector * 2048 + 64 -le $isoSize) {
                    $catOffset = $bootCatalogSector * 2048
                    $fs.Seek($catOffset, 'Begin') | Out-Null
                    $fs.Read($buffer, 0, 2048) | Out-Null
                    $catBytes = $buffer.Clone()
                    
                    # Validation entry
                    $validationId = $catBytes[0]
                    if ($validationId -eq 1) {
                        # Default entry (at offset 32 in catalog)
                        $defaultEntryOffset = 32
                        $bootIndicator = $catBytes[$defaultEntryOffset]
                        $bootMediaType = $catBytes[$defaultEntryOffset + 1]
                        $bootSectorCount = [BitConverter]::ToUInt16($catBytes, $defaultEntryOffset + 6)
                        $bootImageSector = [BitConverter]::ToInt32($catBytes, $defaultEntryOffset + 8)
                        
                        $metadata.BootImageSector = $bootImageSector
                        $metadata.BootMediaType = $bootMediaType
                        
                        # Calculate boot image size
                        if ($bootMediaType -eq 0) {
                            # No emulation - sector count * 512 bytes
                            $metadata.BootImageSize = $bootSectorCount * 512
                        } elseif ($bootMediaType -eq 1) {
                            $metadata.BootImageSize = 1228800  # 1.2MB floppy
                        } elseif ($bootMediaType -eq 2) {
                            $metadata.BootImageSize = 1474560  # 1.44MB floppy
                        } elseif ($bootMediaType -eq 3) {
                            $metadata.BootImageSize = 2949120  # 2.88MB floppy
                        } else {
                            $metadata.BootImageSize = 0
                        }
                        
                        Write-Host "  Boot: Yes (El Torito)"
                        Write-Host "    Catalog sector: $bootCatalogSector"
                        Write-Host "    Image sector: $bootImageSector"
                        Write-Host "    Media type: $bootMediaType"
                    }
                }
            } elseif ($vdType -eq 2 -and $vdId -eq "CD001") {
                # Supplementary Volume Descriptor (Joliet)
                # Check for Joliet escape sequences
                $escSeq = $vdBytes[88..119]
                $isJoliet = ($escSeq[0] -eq 0x25 -and $escSeq[1] -eq 0x2F -and
                            ($escSeq[2] -eq 0x40 -or $escSeq[2] -eq 0x43 -or $escSeq[2] -eq 0x45))
                
                if ($isJoliet) {
                    $metadata.HasJoliet = $true
                    $metadata.SVDSector = $sector
                    
                    # Parse Joliet root directory
                    # ISO 9660 both-endian format: 4 bytes little-endian followed by 4 bytes big-endian
                    # We only need to read the little-endian part (first 4 bytes)
                    $jolietRootOffset = 156
                    $metadata.JolietRootDirSector = [BitConverter]::ToUInt32($vdBytes, $jolietRootOffset + 2)
                    $metadata.JolietRootDirSize = [BitConverter]::ToUInt32($vdBytes, $jolietRootOffset + 10)
                    
                    # Joliet path table
                    $metadata.JolietPathTableSize = [BitConverter]::ToUInt32($vdBytes, 132)
                    $metadata.JolietPathTableLSector = [BitConverter]::ToUInt32($vdBytes, 140)
                    # PathTableMSector is big-endian, need to reverse bytes
                    $jolietPtMBytes = $vdBytes[148..151]
                    [Array]::Reverse($jolietPtMBytes)
                    $metadata.JolietPathTableMSector = [BitConverter]::ToUInt32($jolietPtMBytes, 0)
                    
                    Write-Host "  Joliet: Yes"
                    Write-Host "    Root directory: sector $($metadata.JolietRootDirSector)"
                }
            }
            
            $sector++
        }
        
        # For directory parsing, we need to read sectors on demand
        # Create a helper that reads sectors from the stream
        $readSectorFunc = {
            param([int]$sectorNum)
            $fs.Seek($sectorNum * 2048, 'Begin') | Out-Null
            $sectorBuffer = New-Object byte[] 2048
            $fs.Read($sectorBuffer, 0, 2048) | Out-Null
            return ,$sectorBuffer
        }
        
        # Parse directory tree and detect Rock Ridge
        Write-Host "  Parsing directory tree..."
        $metadata.RootDirectory = Read-SourceIsoDirectoryStreaming -FileStream $fs -Sector $metadata.RootDirSector -Size $metadata.RootDirSize -ParentIndex 1 -Level 1 -IndexCounter ([ref]1) -Metadata $metadata
        
        # Flatten directory list
        $metadata.AllDirectories = [System.Collections.Generic.List[SourceIsoDirectory]]::new()
        Flatten-SourceIsoDirectories -Directory $metadata.RootDirectory -List $metadata.AllDirectories
        
        Write-Host "  Found $($metadata.AllDirectories.Count) directories"
        $fileCount = 0
        foreach ($dir in $metadata.AllDirectories) {
            $fileCount += $dir.Files.Count
        }
        Write-Host "  Found $fileCount files"
        Write-Host "  Rock Ridge: $($metadata.HasRockRidge)"
        
        return $metadata
    } finally {
        $fs.Close()
    }
}

function Read-SourceIsoDirectory {
    param(
        [byte[]]$IsoBytes,
        [int]$Sector,
        [int]$Size,
        [int]$ParentIndex,
        [int]$Level,
        [ref]$IndexCounter,
        [SourceIsoMetadata]$Metadata
    )
    
    $dir = [SourceIsoDirectory]::new()
    $dir.Index = $IndexCounter.Value
    $dir.Level = $Level
    $dir.ParentIndex = $ParentIndex
    $dir.Sector = $Sector
    $dir.Size = $Size
    $IndexCounter.Value++
    
    $offset = $Sector * 2048
    $endOffset = $offset + $Size
    
    $entries = @()
    $pos = $offset
    
    # Parse all directory entries
    while ($pos -lt $endOffset) {
        $recordLen = $IsoBytes[$pos]
        if ($recordLen -eq 0) {
            # Skip to next sector boundary
            $sectorPos = $pos % 2048
            if ($sectorPos -gt 0) {
                $pos += 2048 - $sectorPos
            } else {
                $pos++
            }
            continue
        }
        
        $entry = Parse-SourceIsoDirectoryRecord -IsoBytes $IsoBytes -Offset $pos -Metadata $Metadata
        if ($entry) {
            $entries += $entry
        }
        
        $pos += $recordLen
    }
    
    # Process entries (skip . and ..)
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $entry = $entries[$i]
        
        if ($entry.IsDot) {
            # . entry - store System Use for Rock Ridge
            $dir.SystemUse = $entry.SystemUse
            $dir.RockRidge = $entry.RockRidge
            if ($entry.HasRockRidge) { $Metadata.HasRockRidge = $true }
            continue
        }
        
        if ($entry.IsDotDot) {
            continue
        }
        
        if ($entry.IsDirectory) {
            # Recursively read subdirectory
            $childDir = Read-SourceIsoDirectory -IsoBytes $IsoBytes -Sector $entry.Sector -Size $entry.Size -ParentIndex $dir.Index -Level ($Level + 1) -IndexCounter $IndexCounter -Metadata $Metadata
            $childDir.Name = $entry.Name
            $childDir.Iso9660Name = $entry.Iso9660Name
            $childDir.JolietName = $entry.JolietName
            $childDir.RockRidgeName = $entry.RockRidgeName
            $childDir.RockRidge = $entry.RockRidge
            $childDir.SystemUse = $entry.SystemUse
            $dir.Children.Add($childDir)
        } else {
            # File entry
            $file = [SourceIsoFile]::new()
            $file.Name = $entry.Name
            $file.Iso9660Name = $entry.Iso9660Name
            $file.JolietName = $entry.JolietName
            $file.RockRidgeName = $entry.RockRidgeName
            $file.Sector = $entry.Sector
            $file.Length = $entry.Size
            $file.ParentIndex = $dir.Index
            $file.RockRidge = $entry.RockRidge
            $file.SystemUse = $entry.SystemUse
            $dir.Files.Add($file)
            
            # Add to file sector map
            $Metadata.FileSectorMap[$entry.Sector] = $entry.Name
        }
    }
    
    return $dir
}

function Read-SourceIsoDirectoryStreaming {
    param(
        [System.IO.FileStream]$FileStream,
        [long]$Sector,
        [long]$Size,
        [int]$ParentIndex,
        [int]$Level,
        [ref]$IndexCounter,
        [SourceIsoMetadata]$Metadata
    )
    
    $dir = [SourceIsoDirectory]::new()
    $dir.Index = $IndexCounter.Value
    $dir.Level = $Level
    $dir.ParentIndex = $ParentIndex
    $dir.Sector = $Sector
    $dir.Size = $Size
    $IndexCounter.Value++
    
    # Read directory sectors into a buffer
    $dirBytes = New-Object byte[] $Size
    $dirOffset = $Sector * 2048
    $FileStream.Seek($dirOffset, 'Begin') | Out-Null
    
    # Read all sectors for this directory
    $bytesRemaining = $Size
    $bufferOffset = 0
    while ($bytesRemaining -gt 0) {
        $sectorNum = $Sector + [Math]::Floor($bufferOffset / 2048)
        $FileStream.Seek($sectorNum * 2048, 'Begin') | Out-Null
        $sectorOffset = $bufferOffset % 2048
        $bytesInSector = [Math]::Min(2048 - $sectorOffset, $bytesRemaining)
        
        # Read from current position in sector
        if ($sectorOffset -gt 0) {
            $tempBuffer = New-Object byte[] 2048
            $FileStream.Read($tempBuffer, 0, 2048) | Out-Null
            [Array]::Copy($tempBuffer, $sectorOffset, $dirBytes, $bufferOffset, $bytesInSector)
        } else {
            $FileStream.Read($dirBytes, $bufferOffset, $bytesInSector) | Out-Null
        }
        
        $bufferOffset += $bytesInSector
        $bytesRemaining -= $bytesInSector
    }
    
    $entries = @()
    $pos = 0
    
    # Parse all directory entries
    while ($pos -lt $Size) {
        $recordLen = $dirBytes[$pos]
        if ($recordLen -eq 0) {
            # Skip to next sector boundary
            $sectorPos = $pos % 2048
            if ($sectorPos -gt 0) {
                $pos += 2048 - $sectorPos
            } else {
                $pos++
            }
            continue
        }
        
        $entry = Parse-SourceIsoDirectoryRecord -IsoBytes $dirBytes -Offset $pos -Metadata $Metadata
        if ($entry) {
            $entries += $entry
        }
        
        $pos += $recordLen
    }
    
    # Process entries (skip . and ..)
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $entry = $entries[$i]
        
        if ($entry.IsDot) {
            # . entry - store System Use for Rock Ridge
            $dir.SystemUse = $entry.SystemUse
            $dir.RockRidge = $entry.RockRidge
            if ($entry.HasRockRidge) { $Metadata.HasRockRidge = $true }
            continue
        }
        
        if ($entry.IsDotDot) {
            continue
        }
        
        if ($entry.IsDirectory) {
            # Recursively read subdirectory
            $childDir = Read-SourceIsoDirectoryStreaming -FileStream $FileStream -Sector $entry.Sector -Size $entry.Size -ParentIndex $dir.Index -Level ($Level + 1) -IndexCounter $IndexCounter -Metadata $Metadata
            $childDir.Name = $entry.Name
            $childDir.Iso9660Name = $entry.Iso9660Name
            $childDir.JolietName = $entry.JolietName
            $childDir.RockRidgeName = $entry.RockRidgeName
            $childDir.RockRidge = $entry.RockRidge
            $childDir.SystemUse = $entry.SystemUse
            $dir.Children.Add($childDir)
        } else {
            # File entry
            $file = [SourceIsoFile]::new()
            $file.Name = $entry.Name
            $file.Iso9660Name = $entry.Iso9660Name
            $file.JolietName = $entry.JolietName
            $file.RockRidgeName = $entry.RockRidgeName
            $file.Sector = $entry.Sector
            $file.Length = $entry.Size
            $file.ParentIndex = $dir.Index
            $file.RockRidge = $entry.RockRidge
            $file.SystemUse = $entry.SystemUse
            $dir.Files.Add($file)
            
            # Add to file sector map
            $Metadata.FileSectorMap[$entry.Sector] = $entry.Name
        }
    }
    
    return $dir
}

function Parse-SourceIsoDirectoryRecord {
    param(
        [byte[]]$IsoBytes,
        [int]$Offset,
        [SourceIsoMetadata]$Metadata
    )
    
    $recordLen = $IsoBytes[$Offset]
    if ($recordLen -lt 34) { return $null }
    
    $entry = @{
        IsDirectory = $false
        IsDot = $false
        IsDotDot = $false
        Name = ""
        Iso9660Name = ""
        JolietName = ""
        RockRidgeName = ""
        Sector = [uint32]0
        Size = [uint32]0
        SystemUse = $null
        RockRidge = @{}
        HasRockRidge = $false
    }
    
    # Parse directory record fields
    # ISO 9660 both-endian: little-endian at offset, big-endian at offset+4
    # Use unsigned 32-bit to handle files up to 4GB (for files > 4GB, Rock Ridge is needed)
    $entry.Sector = [BitConverter]::ToUInt32($IsoBytes, $Offset + 2)
    $entry.Size = [BitConverter]::ToUInt32($IsoBytes, $Offset + 10)
    $flags = $IsoBytes[$Offset + 25]
    $entry.IsDirectory = ($flags -band 2) -ne 0
    
    $lenFi = $IsoBytes[$Offset + 32]
    $fiStart = $Offset + 33
    
    # Parse filename
    if ($lenFi -eq 1) {
        $fiByte = $IsoBytes[$fiStart]
        if ($fiByte -eq 0) {
            $entry.IsDot = $true
            $entry.Name = "."
        } elseif ($fiByte -eq 1) {
            $entry.IsDotDot = $true
            $entry.Name = ".."
        }
    } else {
        # Read filename bytes
        $fiBytes = New-Object byte[] $lenFi
        [Array]::Copy($IsoBytes, $fiStart, $fiBytes, 0, $lenFi)
        
        # Check for Joliet (UCS-2) by looking for null bytes
        $isJoliet = $false
        for ($i = 0; $i -lt $lenFi - 1; $i += 2) {
            if ($fiBytes[$i] -eq 0) {
                $isJoliet = $true
                break
            }
        }
        
        if ($isJoliet) {
            # Joliet UCS-2 name
            $name = ""
            for ($i = 0; $i -lt $lenFi - 1; $i += 2) {
                $ch = ($fiBytes[$i] -shl 8) -bor $fiBytes[$i + 1]
                if ($ch -gt 0) { $name += [char]$ch }
            }
            $entry.JolietName = $name
            $entry.Name = $name
        } else {
            # ISO 9660 name
            $name = [System.Text.Encoding]::ASCII.GetString($fiBytes).Trim()
            # Remove version number (;1)
            if ($name -match '^(.+);(\d+)$') {
                $name = $matches[1]
            }
            $entry.Iso9660Name = $name
            $entry.Name = $name
        }
    }
    
    # Parse System Use field for Rock Ridge
    $suStart = $fiStart + $lenFi
    if ($lenFi % 2 -eq 0) { $suStart++ }  # Padding byte
    $suLen = $recordLen - ($suStart - $Offset)
    
    if ($suLen -gt 0) {
        $suBytes = New-Object byte[] $suLen
        [Array]::Copy($IsoBytes, $suStart, $suBytes, 0, $suLen)
        $entry.SystemUse = $suBytes
        
        # Parse Rock Ridge extensions
        $rr = Parse-RockRidgeSystemUse -SystemUseBytes $suBytes
        if ($rr) {
            $entry.RockRidge = $rr
            $entry.HasRockRidge = $true
            if ($rr.ContainsKey('NM')) {
                $entry.RockRidgeName = $rr['NM']
                $entry.Name = $rr['NM']
            }
        }
    }
    
    return $entry
}

function Parse-RockRidgeSystemUse {
    param([byte[]]$SystemUseBytes)
    
    $result = @{}
    $pos = 0
    
    while ($pos -lt $SystemUseBytes.Length - 4) {
        $sig1 = [char]$SystemUseBytes[$pos]
        $sig2 = [char]$SystemUseBytes[$pos + 1]
        $len = $SystemUseBytes[$pos + 2]
        
        if ($len -lt 4 -or $pos + $len -gt $SystemUseBytes.Length) { break }
        
        $signature = "$sig1$sig2"
        
        switch ($signature) {
            'SP' {
                # SUSP System Use Sharing Protocol
                $result['SP'] = $true
            }
            'RR' {
                # Rock Ridge extension indicator
                $result['RR'] = $true
            }
            'NM' {
                # Alternate Name
                $flags = $SystemUseBytes[$pos + 4]
                $nameLen = $len - 5
                if ($nameLen -gt 0) {
                    $nameBytes = New-Object byte[] $nameLen
                    [Array]::Copy($SystemUseBytes, $pos + 5, $nameBytes, 0, $nameLen)
                    $result['NM'] = [System.Text.Encoding]::UTF8.GetString($nameBytes)
                }
            }
            'PX' {
                # POSIX attributes
                if ($len -ge 44) {
                    $mode = [BitConverter]::ToUInt32($SystemUseBytes, $pos + 4)
                    $links = [BitConverter]::ToUInt32($SystemUseBytes, $pos + 12)
                    $uid = [BitConverter]::ToUInt32($SystemUseBytes, $pos + 20)
                    $gid = [BitConverter]::ToUInt32($SystemUseBytes, $pos + 28)
                    $result['PX'] = @{
                        Mode = $mode
                        Links = $links
                        UID = $uid
                        GID = $gid
                    }
                }
            }
            'TF' {
                # Time Stamp
                $flags = $SystemUseBytes[$pos + 4]
                $result['TF'] = @{ Flags = $flags }
            }
            'CE' {
                # Continuation Entry - note the location for later
                $ceSector = [BitConverter]::ToInt32($SystemUseBytes, $pos + 4)
                $ceOffset = [BitConverter]::ToInt32($SystemUseBytes, $pos + 12)
                $ceLength = [BitConverter]::ToInt32($SystemUseBytes, $pos + 20)
                $result['CE'] = @{
                    Sector = $ceSector
                    Offset = $ceOffset
                    Length = $ceLength
                }
            }
        }
        
        $pos += $len
    }
    
    if ($result.Count -eq 0) { return $null }
    return $result
}

function Flatten-SourceIsoDirectories {
    param(
        [SourceIsoDirectory]$Directory,
        [System.Collections.Generic.List[SourceIsoDirectory]]$List
    )
    
    $List.Add($Directory)
    foreach ($child in $Directory.Children) {
        Flatten-SourceIsoDirectories -Directory $child -List $List
    }
}

function Get-SourceIsoFile {
    param(
        [SourceIsoDirectory]$Root,
        [string]$Path
    )
    
    $parts = $Path -split '[\\/]' | Where-Object { $_ -ne '' }
    $current = $Root
    
    for ($i = 0; $i -lt $parts.Count; $i++) {
        $part = $parts[$i]
        $isLast = ($i -eq $parts.Count - 1)
        
        if ($isLast) {
            # Look for file
            foreach ($file in $current.Files) {
                if ($file.Name -eq $part -or $file.Iso9660Name -eq $part -or $file.RockRidgeName -eq $part) {
                    return $file
                }
            }
            return $null
        } else {
            # Look for directory
            $found = $false
            foreach ($child in $current.Children) {
                if ($child.Name -eq $part -or $child.Iso9660Name -eq $part -or $child.RockRidgeName -eq $part) {
                    $current = $child
                    $found = $true
                    break
                }
            }
            if (-not $found) { return $null }
        }
    }
    
    return $null
}

function Convert-SourceIsoToTree {
    param(
        [SourceIsoDirectory]$SourceDir,
        [int]$Level,
        [int]$ParentIndex,
        [ref]$IndexCounter,
        [string]$ParentPath = ""
    )
    
    # Convert SourceIsoDirectory to IsoDirectory format
    $dir = [IsoDirectory]::new()
    $dir.Index = $IndexCounter.Value
    $dir.Level = $Level
    $dir.ParentIndex = $ParentIndex
    $dir.Name = $SourceDir.Name
    
    # Build full path - root directory has empty name
    if ($Level -eq 1) {
        $dir.FullPath = ""  # Root directory marker
    } else {
        $dir.FullPath = if ($ParentPath) { Join-Path $ParentPath $SourceDir.Name } else { $SourceDir.Name }
    }
    $IndexCounter.Value++
    
    # Store source sector for streaming copy
    $dir | Add-Member -MemberType NoteProperty -Name SourceSector -Value $SourceDir.Sector -Force
    $dir | Add-Member -MemberType NoteProperty -Name SourceSize -Value $SourceDir.Size -Force
    $dir | Add-Member -MemberType NoteProperty -Name SourceRockRidge -Value $SourceDir.RockRidge -Force
    $dir | Add-Member -MemberType NoteProperty -Name SourceSystemUse -Value $SourceDir.SystemUse -Force
    $dir | Add-Member -MemberType NoteProperty -Name IsFromSourceIso -Value $true -Force
    
    # Convert files
    foreach ($srcFile in $SourceDir.Files) {
        $file = [IsoFile]::new()
        $file.Name = $srcFile.Name
        $file.FullPath = if ($dir.FullPath) { Join-Path $dir.FullPath $srcFile.Name } else { $srcFile.Name }
        $file.Length = $srcFile.Length
        
        # Store source sector for streaming copy
        $file | Add-Member -MemberType NoteProperty -Name SourceSector -Value $srcFile.Sector -Force
        $file | Add-Member -MemberType NoteProperty -Name SourceRockRidge -Value $srcFile.RockRidge -Force
        $file | Add-Member -MemberType NoteProperty -Name SourceSystemUse -Value $srcFile.SystemUse -Force
        $file | Add-Member -MemberType NoteProperty -Name IsFromSourceIso -Value $true -Force
        
        $dir.Files.Add($file)
    }
    
    # Recursively convert children
    foreach ($srcChild in $SourceDir.Children) {
        $childPath = if ($Level -eq 1) { "" } else { $dir.FullPath }
        $child = Convert-SourceIsoToTree -SourceDir $srcChild -Level ($Level + 1) -ParentIndex $dir.Index -IndexCounter $IndexCounter -ParentPath $childPath
        $dir.Children.Add($child)
    }
    
    return $dir
}

function Get-ISO9660Name {
    param([string]$Name, [bool]$IsDirectory, [bool]$Level1 = $false)
    if ($IsDirectory) {
        $upperName = $Name.ToUpper() -replace '[^A-Z0-9_]', '_'
        if ($Level1) {
            # ISO 9660 Level 1: 8 characters max for directories
            return $upperName.Substring(0, [Math]::Min(8, $upperName.Length))
        } else {
            # ISO 9660 Level 2: 31 characters max
            return $upperName.Substring(0, [Math]::Min(31, $upperName.Length))
        }
    } else {
        # Extract extension BEFORE character replacement
        $originalExt = [System.IO.Path]::GetExtension($Name).TrimStart('.')
        $originalBase = [System.IO.Path]::GetFileNameWithoutExtension($Name)
        
        $base = $originalBase.ToUpper() -replace '[^A-Z0-9_]', '_'
        $ext = $originalExt.ToUpper() -replace '[^A-Z0-9_]', '_'
        
        if ($Level1) {
            # ISO 9660 Level 1: 8.3 format (8 char base, 3 char extension)
            $base = $base.Substring(0, [Math]::Min(8, $base.Length))
            $ext = $ext.Substring(0, [Math]::Min(3, $ext.Length))
            if ($ext) { return "$base.$ext;1" } else { return "$base;1" }
        } else {
            # ISO 9660 Level 2: up to 30 characters total (plus the dot = 31)
            if ($ext) {
                $ext = $ext.Substring(0, [Math]::Min(14, $ext.Length))
                $base = $base.Substring(0, [Math]::Min(30 - $ext.Length, $base.Length))
                return "$base.$ext;1"
            } else {
                $base = $base.Substring(0, [Math]::Min(30, $base.Length))
                return "$base;1"
            }
        }
    }
}

function Get-JolietName {
    param([string]$Name)
    $clean = $Name -replace '[*/:;?\\]', '_'
    return $clean.Substring(0, [Math]::Min(64, $clean.Length))
}

# ------------------------------------------------------------------------------
# ISO 9660 Filename Mangling for Collision Avoidance
# ------------------------------------------------------------------------------
# ISO 9660 Level 2 allows up to 31 characters for names.
# When multiple files have the same name (after uppercasing and character
# substitution), we need to mangle names to ensure uniqueness.
# Algorithm: Use SFN (Short File Name) style mangling with tilde suffix.

function Get-MangledISO9660Names {
    param(
        [System.Collections.Generic.List[object]]$Items,
        [bool]$IsFiles,
        [bool]$Level1 = $false
    )
    
    $result = @{}
    
    if ($Items.Count -eq 0) { return $result }
    
    # Step 1: Generate initial names and detect collisions
    $initialNames = @{}
    $collisionGroups = @{}  # Groups of items that collide
    
    foreach ($item in $Items) {
        $name = if ($IsFiles) { $item.Name } else { $item.Name }
        
        if ($IsFiles) {
            $originalExt = [System.IO.Path]::GetExtension($name).TrimStart('.')
            $originalBase = [System.IO.Path]::GetFileNameWithoutExtension($name)
            
            $base = $originalBase.ToUpper() -replace '[^A-Z0-9_]', '_'
            $ext = $originalExt.ToUpper() -replace '[^A-Z0-9_]', '_'
            
            if ($Level1) {
                # ISO 9660 Level 1: 8.3 format
                $base = $base.Substring(0, [Math]::Min(8, $base.Length))
                $ext = $ext.Substring(0, [Math]::Min(3, $ext.Length))
                $isoName = if ($ext) { "$base.$ext;1" } else { "$base;1" }
            } else {
                # ISO 9660 Level 2: up to 30 characters total (plus the dot = 31)
                if ($ext) {
                    $ext = $ext.Substring(0, [Math]::Min(14, $ext.Length))
                    $base = $base.Substring(0, [Math]::Min(30 - $ext.Length, $base.Length))
                    $isoName = "$base.$ext;1"
                } else {
                    $base = $base.Substring(0, [Math]::Min(30, $base.Length))
                    $isoName = "$base;1"
                }
            }
        } else {
            $upperName = $name.ToUpper() -replace '[^A-Z0-9_]', '_'
            if ($Level1) {
                # ISO 9660 Level 1: 8 characters max for directories
                $isoName = $upperName.Substring(0, [Math]::Min(8, $upperName.Length))
            } else {
                # ISO 9660 Level 2: 31 characters max
                $isoName = $upperName.Substring(0, [Math]::Min(31, $upperName.Length))
            }
        }
        
        $initialNames[$item] = $isoName
        
        # Group by the initial ISO name to detect collisions
        if (-not $collisionGroups.ContainsKey($isoName)) {
            $collisionGroups[$isoName] = @()
        }
        $collisionGroups[$isoName] += $item
    }
    
    # Step 2: Process each group - mangle if collision detected
    foreach ($groupKey in $collisionGroups.Keys) {
        $group = $collisionGroups[$groupKey]
        
        if ($group.Count -eq 1) {
            # No collision - use original name
            $result[$group[0]] = $groupKey
        } else {
            # Collision detected - mangle all names in this group
            # Sort by original name to ensure consistent ordering
            $sortedGroup = $group | Sort-Object { if ($IsFiles) { $_.Name } else { $_.Name } }
            
            $sequence = 1
            foreach ($item in $sortedGroup) {
                $name = if ($IsFiles) { $item.Name } else { $item.Name }
                
                if ($IsFiles) {
                    $originalExt = [System.IO.Path]::GetExtension($name).TrimStart('.')
                    $originalBase = [System.IO.Path]::GetFileNameWithoutExtension($name)
                    
                    $base = $originalBase.ToUpper() -replace '[^A-Z0-9_]', '_'
                    $ext = $originalExt.ToUpper() -replace '[^A-Z0-9_]', '_'
                    
                    if ($Level1) {
                        # ISO 9660 Level 1: 8.3 format with mangling
                        $ext = $ext.Substring(0, [Math]::Min(3, $ext.Length))
                        $mangledBase = $base.Substring(0, [Math]::Min(6, $base.Length))
                        $suffix = if ($sequence -le 9) { "~$sequence" } elseif ($sequence -eq 10) { "~0" } else { [char](64 + $sequence - 10) }
                        $finalBase = $mangledBase + $suffix
                        $isoName = if ($ext) { "$finalBase.$ext;1" } else { "$finalBase;1" }
                    } else {
                        # ISO 9660 Level 2: mangle with tilde suffix
                        if ($ext) {
                            $ext = $ext.Substring(0, [Math]::Min(14, $ext.Length))
                            $baseLimit = 30 - $ext.Length - 2 # Reserve space for ~1
                            $mangledBase = $base.Substring(0, [Math]::Min($baseLimit, $base.Length))
                        } else {
                            $mangledBase = $base.Substring(0, [Math]::Min(28, $base.Length))
                        }
                        
                        $suffix = if ($sequence -le 9) { "~$sequence" } elseif ($sequence -eq 10) { "~0" } else { [char](64 + $sequence - 10) }
                        $finalBase = $mangledBase + $suffix
                        
                        $isoName = if ($ext) { "$finalBase.$ext;1" } else { "$finalBase;1" }
                    }
                } else {
                    $upperName = $name.ToUpper() -replace '[^A-Z0-9_]', '_'
                    if ($Level1) {
                        # ISO 9660 Level 1: 8 characters max for directories
                        $base = $upperName.Substring(0, [Math]::Min(6, $upperName.Length))
                        $suffix = if ($sequence -le 9) { "~$sequence" } elseif ($sequence -eq 10) { "~0" } else { [char](64 + $sequence - 10) }
                        $isoName = ($base + $suffix).Substring(0, [Math]::Min(8, $base.Length + $suffix.Length))
                    } else {
                        # ISO 9660 Level 2: 31 characters max
                        $base = $upperName.Substring(0, [Math]::Min(29, $upperName.Length))
                        $suffix = if ($sequence -le 9) { "~$sequence" } elseif ($sequence -eq 10) { "~0" } else { [char](64 + $sequence - 10) }
                        $isoName = ($base + $suffix).Substring(0, [Math]::Min(31, $base.Length + $suffix.Length))
                    }
                }
                
                $result[$item] = $isoName
                $sequence++
            }
        }
    }
    
    return $result
}

# Wrapper function that handles both files and directories in a single directory
function Get-DirectoryMangledNames {
    param([IsoDirectory]$Directory, [bool]$Level1 = $false)
    
    $fileNames = Get-MangledISO9660Names -Items $Directory.Files -IsFiles $true -Level1 $Level1
    $dirNames = Get-MangledISO9660Names -Items $Directory.Children -IsFiles $false -Level1 $Level1
    
    return @{
        Files = $fileNames
        Directories = $dirNames
    }
}

# ------------------------------------------------------------------------------
# Data Structures
# ------------------------------------------------------------------------------

class IsoDirectory {
    [int]$Index
    [int]$Level
    [int]$ParentIndex
    [string]$Name
    [string]$FullPath
    [System.Collections.Generic.List[IsoDirectory]]$Children
    [System.Collections.Generic.List[object]]$Files
    
    IsoDirectory() {
        $this.Children = [System.Collections.Generic.List[IsoDirectory]]::new()
        $this.Files = [System.Collections.Generic.List[object]]::new()
    }
}

class IsoFile {
    [string]$Name
    [string]$FullPath
    [long]$Length
}

# ------------------------------------------------------------------------------
# Folder Scanning
# ------------------------------------------------------------------------------

function Get-IsoTree {
    param([string]$Path, [int]$Level = 1, [int]$ParentIndex = 1, [ref]$IndexCounter, [bool]$IsRoot = $false)
    
    $dir = [IsoDirectory]::new()
    $dir.Index = $IndexCounter.Value
    $dir.Level = $Level
    $dir.ParentIndex = $ParentIndex
    # For root directory, use empty name (will be displayed as root in ISO)
    # This matches mkisofs behavior where source folder contents go to ISO root
    $dir.Name = if ($IsRoot) { "" } else { Split-Path $Path -Leaf }
    $dir.FullPath = $Path
    $IndexCounter.Value++
    
    # Get subdirectories
    $subdirs = Get-ChildItem -Path $Path -Directory -ErrorAction SilentlyContinue
    foreach ($subdir in $subdirs) {
        $child = Get-IsoTree -Path $subdir.FullName -Level ($Level + 1) -ParentIndex $dir.Index -IndexCounter $IndexCounter
        $dir.Children.Add($child)
    }
    
    # Get files
    $files = Get-ChildItem -Path $Path -File -ErrorAction SilentlyContinue
    $scriptName = Split-Path $PSCommandPath -Leaf
    if (-not $scriptName) { $scriptName = Split-Path $MyInvocation.MyCommand.Path -Leaf }
    foreach ($file in $files) {
        # Exclude the script itself to avoid including it in the ISO
        if ($file.Name -eq $scriptName) { continue }
        $isoFile = [IsoFile]::new()
        $isoFile.Name = $file.Name
        $isoFile.FullPath = $file.FullName
        $isoFile.Length = $file.Length
        $dir.Files.Add($isoFile)
    }
    
    return $dir
}

function Get-FlatDirectories {
    param([IsoDirectory]$Root)
    
    $list = [System.Collections.Generic.List[IsoDirectory]]::new()
    $stack = [System.Collections.Stack]::new()
    $stack.Push($Root)
    
    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        $list.Add($current)
        
        # Add children in reverse order so they process in correct order
        for ($i = $current.Children.Count - 1; $i -ge 0; $i--) {
            $stack.Push($current.Children[$i])
        }
    }
    
    return $list
}

# ------------------------------------------------------------------------------
# Main Script
# ------------------------------------------------------------------------------

# Source ISO handling (Hybrid Mode)
$SourceIsoMetadata = $null
$SourceIsoStream = $null

if ($SourceIso) {
    if (-not (Test-Path $SourceIso)) {
        Write-Error "Source ISO not found: $SourceIso"
        exit 1
    }
    
    # SourceIso mode requires DataFolder to be specified
    if (-not $DataFolder) {
        Write-Error "SourceIso mode requires -DataFolder to be specified."
        Write-Error "Use -DataFolder to specify a folder with additional/modified files."
        Write-Error "Example: -SourceIso original.iso -DataFolder ./patches -Destination output.iso"
        exit 1
    }
    
    Write-Host "Source ISO mode: Modifying existing ISO"
    Write-Host "  Source: $SourceIso"
    
    # Read source ISO metadata
    $SourceIsoMetadata = Read-SourceIsoMetadata -IsoPath $SourceIso
    if (-not $SourceIsoMetadata) {
        Write-Error "Failed to read source ISO metadata"
        exit 1
    }
    
    # Open source ISO as FileStream for streaming copy (supports files > 2GB)
    $SourceIsoStream = [System.IO.File]::OpenRead($SourceIso)
    
    # Inherit settings from source ISO if not specified
    if (-not $VolumeName -or $VolumeName -eq "ISO") {
        $VolumeName = $SourceIsoMetadata.VolumeId
        Write-Host "  Inheriting volume name: $VolumeName"
    }
    
    # Inherit Joliet setting from source
    if (-not $NoJoliet -and -not $SourceIsoMetadata.HasJoliet) {
        $NoJoliet = $true
        Write-Host "  Source ISO has no Joliet, disabling Joliet"
    }
    
    # Inherit Rock Ridge setting from source
    if (-not $NoRockRidge -and -not $SourceIsoMetadata.HasRockRidge) {
        $NoRockRidge = $true
        Write-Host "  Source ISO has no Rock Ridge, disabling Rock Ridge"
    }
    $EnableRockRidge = -not $NoRockRidge
    
    # Inherit boot configuration from source
    if ($SourceIsoMetadata.HasBoot -and -not $BootImage -and -not $BootFile) {
        $EnableBoot = $true
        $BootFileMode = $false  # Boot image data will be extracted from source and written
        $bootImageSector = $SourceIsoMetadata.BootImageSector
        $BootMediaType = $SourceIsoMetadata.BootMediaType
        
        # Extract boot image data from source ISO
        $bootImageSize = $SourceIsoMetadata.BootImageSize
        
        # For no-emulation boot, the boot image is a file inside the ISO
        # We need to find the file at the boot image sector and use its full size
        if ($SourceIsoMetadata.BootMediaType -eq 0) {
            # Search for file at boot image sector
            foreach ($dir in $SourceIsoMetadata.AllDirectories) {
                foreach ($file in $dir.Files) {
                    if ($file.Sector -eq $bootImageSector) {
                        $bootImageSize = $file.Length
                        Write-Host "  Boot image is file: $($file.Name) ($bootImageSize bytes)"
                        break
                    }
                }
                if ($bootImageSize -gt $SourceIsoMetadata.BootImageSize) { break }
            }
        }
        
        if ($bootImageSize -gt 0) {
            $bootImageOffset = $bootImageSector * 2048
            $BootImageData = New-Object byte[] $bootImageSize
            $SourceIsoStream.Seek($bootImageOffset, 'Begin') | Out-Null
            $SourceIsoStream.Read($BootImageData, 0, $bootImageSize) | Out-Null
            $BootImageSectors = [Math]::Max(1, [Math]::Ceiling($bootImageSize / $SectorSize))
            Write-Host "  Inheriting boot configuration from source ISO"
            Write-Host "    Boot image sector: $bootImageSector"
            Write-Host "    Boot media type: $($SourceIsoMetadata.BootMediaType)"
            Write-Host "    Boot image size: $bootImageSize bytes ($BootImageSectors sectors)"
        } else {
            # For no-emulation mode, calculate from sector count in catalog
            $BootImageSectors = 1  # Will be updated when we read the catalog
            Write-Host "  Inheriting boot configuration from source ISO"
            Write-Host "    Boot image sector: $bootImageSector"
            Write-Host "    Boot media type: $($SourceIsoMetadata.BootMediaType)"
        }
    }
    
    # Set default destination if not specified
    # For embedded/companion ISO mode, use DataFolder name for destination (handled later)
    if (-not $Destination -and -not $useEmbeddedIso -and -not $useCompanionIso) {
        $sourceDir = Split-Path $SourceIso -Parent
        $sourceName = [System.IO.Path]::GetFileNameWithoutExtension($SourceIso)
        $Destination = Join-Path $sourceDir "${sourceName}_modified.iso"
    }
    
    # When using SourceIso, DataFolder adds/replace files in the ISO
    # SystemFolder is not used in this mode
    if ($SystemFolder) {
        Write-Warning "SystemFolder is ignored when SourceIso is specified"
        $SystemFolder = $null
        $SystemFolderPath = $null
    }
}

# Temporary file for extracted embedded ISO (if needed)
$ExtractedIsoPath = $null

# Handle embedded ISO - SourceIso is already set in validation section
# No additional handling needed here as SourceIso path is already validated

# Resolve system folder path if specified
if ($SystemFolder) {
    $SystemFolderPath = (Resolve-Path $SystemFolder -ErrorAction Stop).Path
    Write-Host "SystemFolder: $SystemFolderPath"
} else {
    $SystemFolderPath = $null
}

# Resolve data folder path if specified
$DataFolderPath = $null
if ($DataFolder) {
    $DataFolderPath = (Resolve-Path $DataFolder -ErrorAction Stop).Path
    Write-Host "DataFolder: $DataFolderPath"
    Write-Host "PreferData: $PreferData"
}

# Set default destination
# When using embedded ISO or companion ISO, prioritize DataFolder or current directory for destination
if (-not $Destination) {
    if ($useEmbeddedIso -or $useCompanionIso) {
        # Using embedded/companion ISO - use DataFolder or current directory for destination
        if ($DataFolderPath) {
            $parentPath = Split-Path $DataFolderPath -Parent
            $folderName = Split-Path $DataFolderPath -Leaf
            $Destination = Join-Path $parentPath "$folderName.iso"
        } else {
            # Use current directory
            $currentPath = (Get-Location).Path
            $folderName = Split-Path $currentPath -Leaf
            $parentPath = Split-Path $currentPath -Parent
            if ([string]::IsNullOrEmpty($parentPath)) {
                $Destination = "$folderName.iso"
            } else {
                $Destination = Join-Path $parentPath "$folderName.iso"
            }
        }
    } elseif ($SystemFolderPath) {
        $parentPath = Split-Path $SystemFolderPath -Parent
        $folderName = Split-Path $SystemFolderPath -Leaf
        $Destination = Join-Path $parentPath "$folderName.iso"
    } elseif ($DataFolderPath) {
        $parentPath = Split-Path $DataFolderPath -Parent
        $folderName = Split-Path $DataFolderPath -Leaf
        $Destination = Join-Path $parentPath "$folderName.iso"
    } else {
        # Use current directory
        $currentPath = (Get-Location).Path
        $folderName = Split-Path $currentPath -Leaf
        $parentPath = Split-Path $currentPath -Parent
        if ([string]::IsNullOrEmpty($parentPath)) {
            $Destination = "$folderName.iso"
        } else {
            $Destination = Join-Path $parentPath "$folderName.iso"
        }
    }
}
$DestinationPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
Write-Host "Destination: $DestinationPath"

# Check boot configuration
# Modes:
# 1. -BootImage specified: Use external boot image file (floppy/hard disk emulation or no-emulation)
# 2. -BootFile specified: Use file inside ISO as boot loader (no-emulation mode only)
# 3. Embedded system folder with boot params: Use embedded boot configuration
# 4. SourceIso with boot: Inherit boot configuration from source ISO
# 5. No boot config: Create non-bootable ISO

# Initialize boot variables (unless already set by SourceIso)
if (-not $EnableBoot) { $EnableBoot = $false }
if (-not $BootImageData) { $BootImageData = $null }
if (-not $BootImageSectors) { $BootImageSectors = 0 }
if (-not $BootFileMode) { $BootFileMode = $false }  # Track if we're using a file inside the ISO
$BootFilePath = $null   # Full path to boot file in system folder

if ($NoSystem) {
    # NoSystem mode: Create non-bootable ISO
    $EnableBoot = $false
    Write-Host "NoSystem mode: Creating non-bootable ISO"
} elseif ($BootImage) {
    # Mode 1: External boot image file
    $EnableBoot = $true
    $BootImageData = [System.IO.File]::ReadAllBytes($BootImage)
    $BootImageSectors = [Math]::Max(1, [Math]::Ceiling($BootImageData.Length / $SectorSize))
    Write-Host "Boot image: $($BootImageData.Length) bytes ($BootImageSectors sectors) from external file: $BootImage"
} elseif ($BootFile -and $SystemFolderPath) {
    # Mode 2: File inside ISO as boot loader
    $EnableBoot = $true
    $BootFileMode = $true
    
    # Resolve boot file path relative to system folder
    $BootFilePath = Join-Path $SystemFolderPath $BootFile
    if (-not (Test-Path $BootFilePath -PathType Leaf)) {
        Write-Error "Boot file not found in system folder: $BootFile"
        Write-Error "Full path checked: $BootFilePath"
        if ($ExtractedIsoPath) {
            Remove-Item -Path $ExtractedIsoPath -Force -ErrorAction SilentlyContinue
        }
        exit 1
    }
    
    $bootFileInfo = Get-Item $BootFilePath
    Write-Host "Boot file: $($bootFileInfo.Length) bytes from system folder: $BootFile"
    Write-Host "Boot mode: No-emulation (file inside ISO)"
} elseif ($SystemFolderPath) {
    # Mode 3: System folder exists but no boot config - check for default boot files
    Write-Host "No boot configuration specified. Looking for default boot files..."
    
    # Check for common boot file locations
    $defaultBootFiles = @(
        "isolinux.bin",
        "boot/isolinux/isolinux.bin",
        "isolinux/isolinux.bin"
    )
    
    $foundBootFile = $null
    foreach ($defaultFile in $defaultBootFiles) {
        $testPath = Join-Path $SystemFolderPath $defaultFile
        if (Test-Path $testPath -PathType Leaf) {
            $foundBootFile = $defaultFile
            break
        }
    }
    
    if ($foundBootFile) {
        $EnableBoot = $true
        $BootFileMode = $true
        $BootFile = $foundBootFile
        $BootFilePath = Join-Path $SystemFolderPath $BootFile
        $bootFileInfo = Get-Item $BootFilePath
        Write-Host "Found default boot file: $BootFile"
        Write-Host "Boot file: $($bootFileInfo.Length) bytes"
        Write-Host "Boot mode: No-emulation (file inside ISO)"
    } else {
        # No boot configuration available - create non-bootable ISO
        $EnableBoot = $false
        Write-Host "WARNING: No boot configuration found." -ForegroundColor Yellow
        Write-Host "         The ISO will NOT be bootable." -ForegroundColor Yellow
        Write-Host "         Use -BootImage or -BootFile to make it bootable." -ForegroundColor Yellow
    }
} else {
    # No system folder - check if we have SourceIso with boot
    if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot) {
        # Boot is inherited from source ISO - boot config already set at line 1817-1859
        # Do NOT set BootFileMode = true here, as it would prevent boot image data from being written
        $EnableBoot = $true
        # BootFileMode should already be set correctly from SourceIso processing
        Write-Host "Boot inherited from source ISO (El Torito)"
    } else {
        # No boot configuration available
        $EnableBoot = $false
        if (-not $SourceIsoMetadata) {
            Write-Host "No system folder - creating non-bootable ISO"
        }
    }
}

# Truncate volume name
if ($VolumeName.Length -gt 32) { $VolumeName = $VolumeName.Substring(0, 32) }
Write-Host "Volume name: $VolumeName"
Write-Host "Joliet: $(-not $NoJoliet)"
Write-Host "Rock Ridge: $(-not $NoRockRidge)"

# Rock Ridge is enabled by default (unless -NoRockRidge is specified)
$EnableRockRidge = -not $NoRockRidge

# ------------------------------------------------------------------------------
# Merge Folders with Collision Resolution
# ------------------------------------------------------------------------------
# If DataFolder is specified, we need to merge it with SystemFolder.
# Collision resolution:
#   - Default: SystemFolder wins (system must boot)
#   - With -PreferData: DataFolder wins
# We create a temporary merged folder structure for ISO creation.

# Temporary folder for merged content (if needed)
$MergedFolder = $null

if ($DataFolder -and $SystemFolderPath) {
    Write-Host "Merging SystemFolder and DataFolder..."
    
    # Create temporary folder for merged content (use full temp path to avoid short name issues)
    $fullTempPath = if (Test-Path $env:TEMP) { (Get-Item $env:TEMP).FullName } else { $env:TEMP }
    $MergedFolder = Join-Path $fullTempPath "MakeIso_Merged_$(Get-Random)"
    New-Item -Path $MergedFolder -ItemType Directory -Force | Out-Null
    
    # Track collisions for logging
    $script:collisionLog = [System.Collections.Generic.List[string]]::new()
    
    # Function to copy folder contents with collision resolution
    function Copy-FolderWithCollision {
        param(
            [string]$SourcePath,
            [string]$DestPath,
            [string]$SourceName,  # "System" or "Data"
            [bool]$PreferThisSource
        )
        
        # Get all items from source
        $items = Get-ChildItem -Path $SourcePath -ErrorAction SilentlyContinue
        
        foreach ($item in $items) {
            $destItem = Join-Path $DestPath $item.Name
            
            if ($item.PSIsContainer) {
                # Directory
                if (Test-Path $destItem -PathType Container) {
                    # Directory exists, recurse into it
                    Copy-FolderWithCollision -SourcePath $item.FullName -DestPath $destItem -SourceName $SourceName -PreferThisSource $PreferThisSource
                } else {
                    # Create directory and copy contents
                    New-Item -Path $destItem -ItemType Directory -Force | Out-Null
                    Copy-FolderWithCollision -SourcePath $item.FullName -DestPath $destItem -SourceName $SourceName -PreferThisSource $PreferThisSource
                }
            } else {
                # File
                if (Test-Path $destItem -PathType Leaf) {
                    # Collision! File exists
                    if ($PreferThisSource) {
                        # Overwrite with this source's version
                        Copy-Item -Path $item.FullName -Destination $destItem -Force
                        $script:collisionLog.Add("File '$($item.Name)' overwritten by $SourceName (preferred)")
                    } else {
                        # Keep existing file, skip this one
                        $script:collisionLog.Add("File '$($item.Name)' kept from other source (preferred)")
                    }
                } else {
                    # No collision, copy file
                    Copy-Item -Path $item.FullName -Destination $destItem -Force
                }
            }
        }
    }
    
    # First, copy SystemFolder contents (SystemFolder wins by default)
    Copy-FolderWithCollision -SourcePath $SystemFolderPath -DestPath $MergedFolder -SourceName "System" -PreferThisSource (-not $PreferData)
    
    # Then, copy DataFolder contents (DataFolder wins if -PreferData)
    Copy-FolderWithCollision -SourcePath $DataFolderPath -DestPath $MergedFolder -SourceName "Data" -PreferThisSource $PreferData
    
    # Report collisions
    if ($script:collisionLog.Count -gt 0) {
        Write-Host "Resolved $($script:collisionLog.Count) file collisions:"
        foreach ($entry in $script:collisionLog) {
            Write-Host "  $entry"
        }
    }
    
    # Use merged folder as source for ISO creation
    $SourcePath = $MergedFolder
    
    # Update boot file path to point to merged folder
    if ($BootFile -and $BootFileMode) {
        $BootFilePath = Join-Path $MergedFolder $BootFile
        Write-Host "Boot file path updated for merged folder: $BootFilePath"
    }
} elseif ($DataFolder) {
    # DataFolder only (NoSystem mode)
    $SourcePath = $DataFolderPath
} else {
    # No DataFolder, use SystemFolder directly
    $SourcePath = $SystemFolderPath
}

# ==============================================================================
# Hybrid Mode: Source ISO Processing
# ==============================================================================
if ($SourceIsoMetadata) {
    Write-Host "Processing source ISO in hybrid mode..."
    
    # In hybrid mode, we:
    # 1. Keep existing files at their original sector locations
    # 2. Add new files from DataFolder at the end
    # 3. Rebuild directories to include both
    
    # Convert source ISO directory tree to our format
    $indexCounter = [ref]1
    $rootDir = Convert-SourceIsoToTree -SourceDir $SourceIsoMetadata.RootDirectory -Level 1 -ParentIndex 1 -IndexCounter $indexCounter
    $directories = Get-FlatDirectories -Root $rootDir
    Write-Host "Found $($directories.Count) directories from source ISO"
    
    # Count files from source
    $totalFiles = 0
    $totalFileSize = 0
    foreach ($dir in $directories) {
        $totalFiles += $dir.Files.Count
        foreach ($file in $dir.Files) {
            $totalFileSize += $file.Length
        }
    }
    Write-Host "Found $totalFiles files ($totalFileSize bytes) from source ISO"
    
    # Add files from DataFolder if specified
    if ($DataFolder) {
        Write-Host "Adding files from DataFolder: $DataFolderPath"
        $addedFiles = 0
        $addedSize = 0
        $replacedFiles = 0
        $replacedSize = 0
        
        # Build a lookup of existing files by path (relative to ISO root)
        $existingFiles = @{}
        $existingDirs = @{}
        
        function Build-ExistingLookup {
            param([IsoDirectory]$Dir, [string]$Path)
            
            $currentPath = if ($Path) { "$Path/$($Dir.Name)" } else { "" }
            if ($Dir.Level -eq 1) { $currentPath = "" }  # Root
            
            # Add this directory (except root)
            if ($Dir.Level -gt 1) {
                $existingDirs[$currentPath] = $Dir
            }
            
            # Add files in this directory
            foreach ($file in $Dir.Files) {
                $filePath = if ($currentPath) { "$currentPath/$($file.Name)" } else { $file.Name }
                $existingFiles[$filePath] = $file
            }
            
            # Recurse into children
            foreach ($child in $Dir.Children) {
                Build-ExistingLookup -Dir $child -Path $currentPath
            }
        }
        
        Build-ExistingLookup -Dir $rootDir -Path ""
        Write-Host "  Existing files in source ISO: $($existingFiles.Count)"
        Write-Host "  Existing directories in source ISO: $($existingDirs.Count)"
        
        # Function to add a file from DataFolder to the tree
        function Add-DataFileToTree {
            param(
                [IsoDirectory]$Root,
                [string]$RelativePath,
                [string]$FullPath,
                [long]$FileSize,
                [hashtable]$ExistingFiles,
                [hashtable]$ExistingDirs,
                [bool]$PreferData,
                [ref]$AddedFiles,
                [ref]$AddedSize,
                [ref]$ReplacedFiles,
                [ref]$ReplacedSize
            )
            
            # Normalize path separators
            $RelativePath = $RelativePath -replace '\\', '/'
            
            # Check if file already exists
            if ($ExistingFiles.ContainsKey($RelativePath)) {
                if ($PreferData) {
                    # Replace the existing file
                    $existingFile = $ExistingFiles[$RelativePath]
                    
                    # Remove source ISO properties - this file now comes from filesystem
                    $existingFile.PSObject.Properties.Remove('IsFromSourceIso')
                    $existingFile.PSObject.Properties.Remove('SourceSector')
                    $existingFile.PSObject.Properties.Remove('SourceRockRidge')
                    $existingFile.PSObject.Properties.Remove('SourceSystemUse')
                    
                    # Update with new file info
                    $existingFile.FullPath = $FullPath
                    $existingFile.Length = $FileSize
                    
                    $ReplacedFiles.Value++
                    $ReplacedSize.Value += $FileSize
                    return "replaced"
                }
                return "skipped"
            }
            
            # Need to add this file - find or create parent directory
            # IMPORTANT: Use @() to ensure $pathParts is always an array
            # PowerShell's -split returns a string (not array) when there's no delimiter match
            # and indexing into a string returns characters, not elements
            $pathParts = @($RelativePath -split '/')
            $fileName = $pathParts[-1]
            # Get directory path parts (all except the last element which is the filename)
            # IMPORTANT: When Count is 1, we must return empty array, not use range 0..-1
            # because PowerShell's 0..-1 returns (0, -1) not empty!
            if ($pathParts.Count -gt 1) {
                $dirPath = @($pathParts[0..($pathParts.Count - 2)])
            } else {
                $dirPath = @()
            }
            
            # Find or create the directory path
            $currentDir = $Root
            $currentPathStr = ""
            
            for ($i = 0; $i -lt $dirPath.Count; $i++) {
                $dirName = $dirPath[$i]
                $currentPathStr = if ($currentPathStr) { "$currentPathStr/$dirName" } else { $dirName }
                
                # Look for existing child directory (case-insensitive for Windows compatibility)
                $foundDir = $currentDir.Children | Where-Object { $_.Name -ieq $dirName } | Select-Object -First 1
                
                if (-not $foundDir) {
                    # Need to create this directory
                    $newDir = [IsoDirectory]::new()
                    $newDir.Name = $dirName
                    $newDir.Level = $currentDir.Level + 1
                    $newDir.ParentIndex = $currentDir.Index
                    $newDir.FullPath = $currentPathStr
                    # Assign a new index
                    $newDir.Index = $script:nextDataDirIndex++
                    $currentDir.Children.Add($newDir)
                    $currentDir = $newDir
                    $ExistingDirs[$currentPathStr] = $newDir
                } else {
                    $currentDir = $foundDir
                }
            }
            
            # Add the file to the directory
            $newFile = [IsoFile]::new()
            $newFile.Name = $fileName
            $newFile.FullPath = $FullPath
            $newFile.Length = $FileSize
            $currentDir.Files.Add($newFile)
            
            $AddedFiles.Value++
            $AddedSize.Value += $FileSize
            return "added"
        }
        
        # Index counter for new directories from DataFolder
        $script:nextDataDirIndex = 10000  # Start high to avoid conflicts
        
        # Get script path for self-exclusion
        $scriptPathForExclusion = $PSCommandPath
        if (-not $scriptPathForExclusion) {
            $scriptPathForExclusion = $MyInvocation.MyCommand.Path
        }
        
        # Build exclusion list (script itself and companion ISO if used)
        $exclusionPaths = @($scriptPathForExclusion)
        if ($useCompanionIso -and $companionIsoPath) {
            $exclusionPaths += $companionIsoPath
        }
        
        # Scan DataFolder and add files (excluding script and companion ISO)
        $dataFiles = Get-ChildItem -Path $DataFolderPath -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
            $_.FullName -notin $exclusionPaths
        }
        $dataDirs = Get-ChildItem -Path $DataFolderPath -Directory -Recurse -ErrorAction SilentlyContinue
        
        # First, ensure all directories exist in the tree
        foreach ($dataDir in $dataDirs) {
            $relativePath = $dataDir.FullName.Substring($DataFolderPath.Length).TrimStart('\', '/')
            $relativePath = $relativePath -replace '\\', '/'
            
            if ($relativePath -and -not $existingDirs.ContainsKey($relativePath)) {
                # This directory doesn't exist - it will be created when we add files
                # Just log it for now
                Write-Verbose "Will create directory: $relativePath"
            }
        }
        
        # Add all files
        foreach ($dataFile in $dataFiles) {
            $relativePath = $dataFile.FullName.Substring($DataFolderPath.Length).TrimStart('\', '/')
            $relativePath = $relativePath -replace '\\', '/'
            
            $result = Add-DataFileToTree -Root $rootDir -RelativePath $relativePath -FullPath $dataFile.FullName -FileSize $dataFile.Length -ExistingFiles $existingFiles -ExistingDirs $existingDirs -PreferData $PreferData -AddedFiles ([ref]$addedFiles) -AddedSize ([ref]$addedSize) -ReplacedFiles ([ref]$replacedFiles) -ReplacedSize ([ref]$replacedSize)
            
            if ($result -eq "added") {
                Write-Verbose "Added: $relativePath"
            } elseif ($result -eq "replaced") {
                Write-Host "  Replaced (from DataFolder): $relativePath"
            }
        }
        
        # Rebuild the directories list to include new directories
        $directories = Get-FlatDirectories -Root $rootDir
        
        # Re-assign indices for path table ordering
        $pathTableDirectories = $directories | Sort-Object Level, ParentIndex, Name
        $idx = 1
        foreach ($dir in $pathTableDirectories) {
            $dir.Index = $idx++
        }
        # Update parent indices
        foreach ($dir in $pathTableDirectories) {
            if ($dir.Level -gt 1) {
                $parentPath = Split-Path $dir.FullPath -Parent
                $parentPath = $parentPath -replace '\\', '/'
                $parentDir = $pathTableDirectories | Where-Object { $_.FullPath -eq $parentPath } | Select-Object -First 1
                if ($parentDir) {
                    $dir.ParentIndex = $parentDir.Index
                }
            }
        }
        
        # Recount files
        $totalFiles = 0
        $totalFileSize = 0
        foreach ($dir in $directories) {
            $totalFiles += $dir.Files.Count
            foreach ($file in $dir.Files) {
                $totalFileSize += $file.Length
            }
        }
        
        Write-Host "Added $addedFiles new files ($addedSize bytes) from DataFolder"
        Write-Host "Replaced $replacedFiles existing files ($replacedSize bytes) from DataFolder"
        Write-Host "Total after merge: $totalFiles files ($totalFileSize bytes)"
    }
    
    # Create path-table-sorted directory list
    $pathTableDirectories = $directories | Sort-Object Level, ParentIndex, Name
    
} else {
    # Standard mode: Scan folder structure
    Write-Host "Scanning folder structure..."
    $indexCounter = [ref]1
    $rootDir = Get-IsoTree -Path $SourcePath -Level 1 -ParentIndex 1 -IndexCounter $indexCounter -IsRoot $true
    $directories = Get-FlatDirectories -Root $rootDir
    Write-Host "Found $($directories.Count) directories"

    # FIX: Create path-table-sorted directory list per ISO 9660 spec 7.9.2
    # Path table records must be ordered by:
    # 1. Level (ascending)
    # 2. Parent directory number (ascending)
    # 3. Directory identifier (alphabetically)
    $pathTableDirectories = $directories | Sort-Object Level, ParentIndex, Name

    # Count files
    $totalFiles = 0
    $totalFileSize = 0
    foreach ($dir in $directories) {
        $totalFiles += $dir.Files.Count
        foreach ($file in $dir.Files) {
            $totalFileSize += $file.Length
        }
    }
    Write-Host "Found $totalFiles files ($totalFileSize bytes)"
}

# ------------------------------------------------------------------------------
# Compute Mangled ISO 9660 Names (Collision Avoidance)
# ------------------------------------------------------------------------------
# Pre-compute mangled names for all files and directories to handle collisions
# where multiple files/directories have the same first 8 characters.
Write-Host "Computing ISO 9660 mangled names..."

# Hash tables to store mangled names: key = file/directory object, value = mangled ISO name
$script:mangledFileNames = @{}
$script:mangledDirNames = @{}

# Process each directory to detect and resolve collisions
foreach ($dir in $directories) {
    # Mangle directory names (children of this directory)
    if ($dir.Children.Count -gt 0) {
        $dirNames = Get-MangledISO9660Names -Items $dir.Children -IsFiles $false -Level1 $Level1
        foreach ($key in $dirNames.Keys) {
            $script:mangledDirNames[$key] = $dirNames[$key]
        }
    }
    
    # Mangle file names
    if ($dir.Files.Count -gt 0) {
        $fileNames = Get-MangledISO9660Names -Items $dir.Files -IsFiles $true -Level1 $Level1
        foreach ($key in $fileNames.Keys) {
            $script:mangledFileNames[$key] = $fileNames[$key]
        }
    }
}

# Report any collisions detected
$collisionCount = 0
foreach ($dir in $directories) {
    foreach ($file in $dir.Files) {
        $mangled = $script:mangledFileNames[$file]
        $original = Get-ISO9660Name -Name $file.Name -IsDirectory $false -Level1 $Level1
        if ($mangled -ne $original) {
            $collisionCount++
            Write-Host "  File collision: '$($file.Name)' -> '$mangled'"
        }
    }
    foreach ($child in $dir.Children) {
        $mangled = $script:mangledDirNames[$child]
        $original = Get-ISO9660Name -Name $child.Name -IsDirectory $true -Level1 $Level1
        if ($mangled -ne $original) {
            $collisionCount++
            Write-Host "  Dir collision: '$($child.Name)' -> '$mangled'"
        }
    }
}
if ($collisionCount -gt 0) {
    Write-Host "Resolved $collisionCount filename collisions"
}

# Helper function to get mangled ISO 9660 name
function Get-MangledName {
    param($Item, [bool]$IsFile)
    
    if ($IsFile) {
        if ($script:mangledFileNames.ContainsKey($Item)) {
            return $script:mangledFileNames[$Item]
        }
    } else {
        if ($script:mangledDirNames.ContainsKey($Item)) {
            return $script:mangledDirNames[$Item]
        }
    }
    
    # Fallback to original function if not found (shouldn't happen)
    return Get-ISO9660Name -Name $Item.Name -IsDirectory (-not $IsFile) -Level1 $Level1
}

# ------------------------------------------------------------------------------
# Calculate Sector Layout
# ------------------------------------------------------------------------------
Write-Host "Calculating sector layout..."

# System area: sectors 0-15
# Use [long] for sector to handle >2GB files (3GB file = ~1.5M sectors)
[long]$sector = $SystemAreaSectors

# Volume descriptors
$pvdSector = $sector++
if ($EnableBoot) { $bootRecordSector = $sector++ }
if (-not $NoJoliet) { $svdSector = $sector++ }
$vdstSector = $sector++

# Boot catalog and image (only allocate image sectors for external/embedded boot images, not for BootFile mode)
if ($EnableBoot) {
    $bootCatalogSector = $sector++
    if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot) {
        # For SourceIso mode, boot image sector is already set from source
        # We need to ensure the boot image area is not overwritten by directories
        # The boot catalog goes at the current sector, but boot image stays at its original location
        Write-Host "Using boot image from source ISO at sector $bootImageSector"
        # Reserve space for the boot image if it's located before current sector allocation
        # This ensures directories don't overwrite the boot image area
        $bootImageEndSector = $bootImageSector + $BootImageSectors
        if ($bootImageSector -lt $sector) {
            # Boot image area overlaps with our allocation space - need to skip past it
            if ($bootImageEndSector -gt $sector) {
                $sector = $bootImageEndSector
                Write-Host "  Reserved sectors $bootImageSector - $($bootImageEndSector - 1) for boot image"
            }
        }
    } elseif (-not $BootFileMode) {
        $bootImageSector = $sector++
        $sector += $BootImageSectors - 1
    } else {
        # For BootFile mode without SourceIso, will be set later after file locations are calculated
        $bootImageSector = 0
    }
}

# Calculate path table sizes
$isoPathTableSize = 10  # Root entry
$jolietPathTableSize = 10
foreach ($dir in $directories) {
    if ($dir.Level -eq 1) { continue }
    # Use mangled name for ISO 9660 to handle collisions
    $isoName = Get-MangledName -Item $dir -IsFile $false
    $isoPathTableSize += 8 + $isoName.Length
    if ($isoName.Length % 2 -eq 1) { $isoPathTableSize++ }
    
    if (-not $NoJoliet) {
        $jolietName = Get-JolietName -Name $dir.Name
        $jolietPathTableSize += 8 + ($jolietName.Length * 2)
        if (($jolietName.Length * 2) % 2 -eq 1) { $jolietPathTableSize++ }
    }
}

# Path tables
$isoPathTableLSector = $sector++
$isoPathTableMSector = $sector++
$sector += [Math]::Max(0, [Math]::Ceiling($isoPathTableSize / $SectorSize) - 1)

if (-not $NoJoliet) {
    $jolietPathTableLSector = $sector++
    $jolietPathTableMSector = $sector++
    $sector += [Math]::Max(0, [Math]::Ceiling($jolietPathTableSize / $SectorSize) - 1)
}

# Calculate directory sizes and assign sectors
# CRITICAL: ISO 9660 directory records must NOT cross sector boundaries (2048 bytes)
# If a record would cross a boundary, we must pad the remaining bytes and start fresh
$isoDirSectors = @{}
$jolietDirSectors = @{}

foreach ($dir in $directories) {
    # ISO 9660 directory size (use mangled names for collision handling)
    # When Rock Ridge is enabled, we need to add System Use field to each record
    # CRITICAL: Track sector offset to handle boundary crossing
    $isoSize = 0
    $sectorOffset = 0  # Track position within current sector
    
    # For Rock Ridge, the . and .. entries also need System Use field
    # SP record (7 bytes) goes in first entry (.) of root directory
    if ($EnableRockRidge) {
        # Calculate . entry size with Rock Ridge
        # For . entry: 33 bytes header + 1 byte file ID (0x00) + System Use + padding
        $suLenDot = if ($dir.Level -eq 1) {
            Get-RockRidgeSystemUseLength -Name $dir.Name -IsDirectory $true -IncludeSP $true -IncludeCE $true
        } else {
            Get-RockRidgeSystemUseLength -Name $dir.Name -IsDirectory $true -IncludeSP $false -IncludeCE $false
        }
        $dotRecSize = 33 + 1 + $suLenDot
        if ($dotRecSize % 2 -eq 1) { $dotRecSize++ }  # Record must be even
        
        # Check if record would cross sector boundary
        if ($sectorOffset + $dotRecSize -gt $SectorSize) {
            # Pad to end of sector
            $isoSize += ($SectorSize - $sectorOffset)
            $sectorOffset = 0
        }
        $isoSize += $dotRecSize
        $sectorOffset += $dotRecSize
        
        # Calculate .. entry size with Rock Ridge
        # For .. entry: 33 bytes header + 1 byte file ID (0x01) + System Use + padding
        $suLenDotDot = Get-RockRidgeSystemUseLength -Name "" -IsDirectory $true -IncludeSP $false -IncludeCE $false
        $dotDotRecSize = 33 + 1 + $suLenDotDot
        if ($dotDotRecSize % 2 -eq 1) { $dotDotRecSize++ }  # Record must be even
        
        # Check if record would cross sector boundary
        if ($sectorOffset + $dotDotRecSize -gt $SectorSize) {
            # Pad to end of sector
            $isoSize += ($SectorSize - $sectorOffset)
            $sectorOffset = 0
        }
        $isoSize += $dotDotRecSize
        $sectorOffset += $dotDotRecSize
    } else {
        # Standard . and .. entries (34 bytes each)
        # . entry
        if ($sectorOffset + 34 -gt $SectorSize) {
            $isoSize += ($SectorSize - $sectorOffset)
            $sectorOffset = 0
        }
        $isoSize += 34
        $sectorOffset += 34
        # .. entry
        if ($sectorOffset + 34 -gt $SectorSize) {
            $isoSize += ($SectorSize - $sectorOffset)
            $sectorOffset = 0
        }
        $isoSize += 34
        $sectorOffset += 34
    }
    
    foreach ($child in $dir.Children) {
        $name = Get-MangledName -Item $child -IsFile $false
        $recSize = 33 + $name.Length
        if ($name.Length % 2 -eq 0) { $recSize++ }  # Padding after filename
        
        # Add Rock Ridge System Use field length
        # IMPORTANT: ISO 9660 directory records are limited to 255 bytes
        # Calculate available space for Rock Ridge to prevent overflow
        if ($EnableRockRidge) {
            $maxSuLen = 253 - $recSize  # Use 253 instead of 255 to leave room for padding byte
            $suLen = Get-RockRidgeSystemUseLength -Name $child.Name -IsDirectory $true -IncludeSP $false -MaxAvailable $maxSuLen
            $recSize += $suLen
        }
        
        if ($recSize % 2 -eq 1) { $recSize++ }  # Record must be even
        # Cap at 254 (max even value under 255)
        if ($recSize -gt 254) { $recSize = 254 }
        
        # CRITICAL: Check if record would cross sector boundary
        if ($sectorOffset + $recSize -gt $SectorSize) {
            # Pad to end of sector
            $isoSize += ($SectorSize - $sectorOffset)
            $sectorOffset = 0
        }
        $isoSize += $recSize
        $sectorOffset += $recSize
    }
    foreach ($file in $dir.Files) {
        $name = Get-MangledName -Item $file -IsFile $true
        $recSize = 33 + $name.Length
        if ($name.Length % 2 -eq 0) { $recSize++ }  # Padding after filename
        
        # Add Rock Ridge System Use field length
        # IMPORTANT: ISO 9660 directory records are limited to 255 bytes
        # Calculate available space for Rock Ridge to prevent overflow
        if ($EnableRockRidge) {
            $maxSuLen = 253 - $recSize  # Use 253 instead of 255 to leave room for padding byte
            $suLen = Get-RockRidgeSystemUseLength -Name $file.Name -IsDirectory $false -IncludeSP $false -MaxAvailable $maxSuLen
            $recSize += $suLen
        }
        
        if ($recSize % 2 -eq 1) { $recSize++ }  # Record must be even
        # Cap at 254 (max even value under 255)
        if ($recSize -gt 254) { $recSize = 254 }
        
        # CRITICAL: Check if record would cross sector boundary
        if ($sectorOffset + $recSize -gt $SectorSize) {
            # Pad to end of sector
            $isoSize += ($SectorSize - $sectorOffset)
            $sectorOffset = 0
        }
        $isoSize += $recSize
        $sectorOffset += $recSize
    }
    $isoDirSectors[$dir.Index] = [Math]::Max(1, [Math]::Ceiling($isoSize / $SectorSize))
    
    # Joliet directory size (also needs sector boundary handling)
    if (-not $NoJoliet) {
        $jolietSize = 0
        $jolietOffset = 0
        
        # . entry (34 bytes)
        if ($jolietOffset + 34 -gt $SectorSize) {
            $jolietSize += ($SectorSize - $jolietOffset)
            $jolietOffset = 0
        }
        $jolietSize += 34
        $jolietOffset += 34
        
        # .. entry (34 bytes)
        if ($jolietOffset + 34 -gt $SectorSize) {
            $jolietSize += ($SectorSize - $jolietOffset)
            $jolietOffset = 0
        }
        $jolietSize += 34
        $jolietOffset += 34
        
        foreach ($child in $dir.Children) {
            $name = Get-JolietName -Name $child.Name
            $fiLen = $name.Length * 2
            $recSize = 33 + $fiLen
            if ($fiLen % 2 -eq 0) { $recSize++ }
            if ($recSize % 2 -eq 1) { $recSize++ }
            
            # Check if record would cross sector boundary
            if ($jolietOffset + $recSize -gt $SectorSize) {
                $jolietSize += ($SectorSize - $jolietOffset)
                $jolietOffset = 0
            }
            $jolietSize += $recSize
            $jolietOffset += $recSize
        }
        foreach ($file in $dir.Files) {
            $name = Get-JolietName -Name $file.Name
            $fiLen = $name.Length * 2
            $recSize = 33 + $fiLen
            if ($fiLen % 2 -eq 0) { $recSize++ }
            if ($recSize % 2 -eq 1) { $recSize++ }
            
            # Check if record would cross sector boundary
            if ($jolietOffset + $recSize -gt $SectorSize) {
                $jolietSize += ($SectorSize - $jolietOffset)
                $jolietOffset = 0
            }
            $jolietSize += $recSize
            $jolietOffset += $recSize
        }
        $jolietDirSectors[$dir.Index] = [Math]::Max(1, [Math]::Ceiling($jolietSize / $SectorSize))
    }
}

# Helper function to skip reserved sectors (boot image area from SourceIso)
function Skip-ReservedSectors {
    param([ref]$SectorRef, [long]$ReservedStart, [long]$ReservedEnd)
    if ($ReservedStart -gt 0 -and $ReservedEnd -gt $ReservedStart) {
        if ($SectorRef.Value -ge $ReservedStart -and $SectorRef.Value -lt $ReservedEnd) {
            Write-Host "  Skipping reserved sectors $ReservedStart - $($ReservedEnd - 1) (current: $($SectorRef.Value))"
            $SectorRef.Value = $ReservedEnd
        }
    }
}

# Calculate boot image reserved area for SourceIso mode
$bootImageReservedStart = 0
$bootImageReservedEnd = 0
if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot -and $BootImageSectors -gt 0) {
    $bootImageReservedStart = $bootImageSector
    $bootImageReservedEnd = $bootImageSector + $BootImageSectors
    Write-Host "Boot image reserved area: sectors $bootImageReservedStart - $($bootImageReservedEnd - 1)"
}

# Assign ISO 9660 directory sectors
$isoDirLocations = @{}
foreach ($dir in $directories) {
    # Skip reserved sectors (boot image area)
    Skip-ReservedSectors -SectorRef ([ref]$sector) -ReservedStart $bootImageReservedStart -ReservedEnd $bootImageReservedEnd
    $isoDirLocations[$dir.Index] = $sector
    $sector += $isoDirSectors[$dir.Index]
}

# Reserve a sector for Rock Ridge ER (Extension Record) continuation area
# This is required for isoinfo to recognize Rock Ridge extension
$rrExtensionSector = 0
if ($EnableRockRidge) {
    $rrExtensionSector = $sector++
    Write-Host "Rock Ridge ER continuation sector: $rrExtensionSector"
}

# Assign Joliet directory sectors
$jolietDirLocations = @{}
if (-not $NoJoliet) {
    foreach ($dir in $directories) {
        # Skip reserved sectors (boot image area)
        Skip-ReservedSectors -SectorRef ([ref]$sector) -ReservedStart $bootImageReservedStart -ReservedEnd $bootImageReservedEnd
        $jolietDirLocations[$dir.Index] = $sector
        $sector += $jolietDirSectors[$dir.Index]
    }
}

# Assign file sectors
$fileLocations = @{}
foreach ($dir in $directories) {
    foreach ($file in $dir.Files) {
        # Skip reserved sectors (boot image area)
        Skip-ReservedSectors -SectorRef ([ref]$sector) -ReservedStart $bootImageReservedStart -ReservedEnd $bootImageReservedEnd
        $fileLocations[$file.FullPath] = $sector
        $sector += [Math]::Max(1, [Math]::Ceiling($file.Length / $SectorSize))
    }
}

# For BootFile mode: Find the boot file's LBA and set up boot catalog entry
# Also for SourceIso no-emulation mode, find the NEW location of the boot file
$BootFileLBA = 0
$BootFileSize = 0
if ($EnableBoot -and ($BootFileMode -or ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot -and $SourceIsoMetadata.BootMediaType -eq 0))) {
    # For SourceIso mode, need to find the NEW location of the boot file
    if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot) {
        # For no-emulation boot, find the boot file (isolinux.bin) in the new ISO
        if ($SourceIsoMetadata.BootMediaType -eq 0) {
            # Find isolinux.bin in the new file locations
            $bootFileFound = $false
            foreach ($dir in $directories) {
                foreach ($file in $dir.Files) {
                    if ($file.Name -ieq "isolinux.bin" -or $file.Name -ieq "ISOLINUX.BIN") {
                        $BootFileLBA = $fileLocations[$file.FullPath]
                        $bootImageSector = $BootFileLBA  # Update boot catalog entry
                        $BootFileSize = $file.Length
                        $bootFileFound = $true
                        Write-Host "Found isolinux.bin at NEW sector $BootFileLBA (was at sector $($SourceIsoMetadata.BootImageSector) in source ISO)"
                        break
                    }
                }
                if ($bootFileFound) { break }
            }
            if (-not $bootFileFound) {
                Write-Warning "Could not find isolinux.bin in new ISO - using original sector $bootImageSector"
                $BootFileLBA = $bootImageSector
            }
        } else {
            # For floppy/hd emulation, the boot image is embedded data, not a file
            # Use the sector where we wrote the boot image data
            $BootFileLBA = $bootImageSector
            Write-Host "Using boot image from source ISO at sector $bootImageSector (emulation mode $($SourceIsoMetadata.BootMediaType))"
        }
    } elseif ($BootFilePath -and $fileLocations.ContainsKey($BootFilePath)) {
        # Find the boot file in the file locations
        $BootFileLBA = $fileLocations[$BootFilePath]
        $bootFileInfo = Get-Item $BootFilePath
        $BootFileSize = $bootFileInfo.Length
        $bootImageSector = $BootFileLBA  # Use this for the boot catalog entry
        Write-Host "Boot file LBA: $BootFileLBA (sector $BootFileLBA)"
        Write-Host "Boot file size: $BootFileSize bytes ($([Math]::Ceiling($BootFileSize / $SectorSize)) sectors)"
    } else {
        Write-Error "Boot file not found in ISO file list: $BootFilePath"
        Write-Error "This should not happen - the file should have been found during folder scan."
        exit 1
    }
}

# FIX: Add 150 sectors (300KB) lead-out padding for CD-ROM read-ahead compatibility
# This prevents QEMU/SeaBIOS from getting I/O errors when reading near the end
$volumeSpaceSize = $sector + 150
Write-Host "Volume size: $volumeSpaceSize sectors ($($volumeSpaceSize * $SectorSize) bytes)"

# ------------------------------------------------------------------------------
# Create ISO Image
# ------------------------------------------------------------------------------
Write-Host "Creating ISO image..."

# Use temp file for ISO creation (supports >2GB, unlike MemoryStream)
$tempIsoPath = [System.IO.Path]::GetTempFileName()
$isoFileStream = [System.IO.File]::Create($tempIsoPath)
$bw = New-Object System.IO.BinaryWriter($isoFileStream)
$timestamp = Get-Date

# --- System Area ---
$bw.Write((New-Object byte[] ($SectorSize * $SystemAreaSectors)))

# --- Primary Volume Descriptor ---
$isoFileStream.Position = $pvdSector * $SectorSize
$bw.Write([byte]1)
$bw.Write([System.Text.Encoding]::ASCII.GetBytes("CD001"))
$bw.Write([byte]1)
$bw.Write([byte]0)
$bw.Write([System.Text.Encoding]::ASCII.GetBytes("".PadRight(32)))
$bw.Write([System.Text.Encoding]::ASCII.GetBytes($VolumeName.PadRight(32).ToUpper()))
$bw.Write((New-Object byte[] 8))
Write-BothEndian32 $volumeSpaceSize
$bw.Write((New-Object byte[] 32))
Write-BothEndian16 1
Write-BothEndian16 1
Write-BothEndian16 $SectorSize
Write-BothEndian32 $isoPathTableSize
Write-LE32 $isoPathTableLSector
Write-LE32 0
Write-BE32 $isoPathTableMSector
Write-BE32 0

# Root directory record (34 bytes)
$rootLoc = $isoDirLocations[1]
$rootSize = $isoDirSectors[1] * $SectorSize
$bw.Write([byte]34)
$bw.Write([byte]0)
Write-BothEndian32 $rootLoc
Write-BothEndian32 $rootSize
$date = Get-ISODate $timestamp
foreach ($b in $date) { $bw.Write([byte]$b) }
$bw.Write([byte]2)  # Flags: directory
$bw.Write([byte]0)  # File unit size
$bw.Write([byte]0)  # Interleave gap
Write-BothEndian16 1
$bw.Write([byte]1)  # LEN_FI
$bw.Write([byte]0)  # File ID (root)
$bw.Write((New-Object byte[] ($SectorSize - 156 - 34)))  # FIX: Corrected exact padding length

# --- Boot Record Volume Descriptor ---
if ($EnableBoot) {
    # Ensure we're at the correct position for Boot Record (sector 17)
    $isoFileStream.Position = $bootRecordSector * $SectorSize
    $bw.Write([byte]0)
    $bw.Write([System.Text.Encoding]::ASCII.GetBytes("CD001"))
    $bw.Write([byte]1)
    
    # FIX: "EL TORITO SPECIFICATION" Must be null padded, not space padded!
    $sysIdBytes = [System.Text.Encoding]::ASCII.GetBytes("EL TORITO SPECIFICATION")
    $paddedId = New-Object byte[] 32
    [Array]::Copy($sysIdBytes, $paddedId, $sysIdBytes.Length)
    $bw.Write($paddedId)
    
    $bw.Write((New-Object byte[] 32))
    Write-LE32 $bootCatalogSector
    $bw.Write((New-Object byte[] ($SectorSize - 75)))  # FIX: Corrected exact padding length
}

# --- Supplementary Volume Descriptor ---
if (-not $NoJoliet) {
    $svdStart = if ($EnableBoot) { 18 } else { 17 }
    $isoFileStream.Position = $svdStart * $SectorSize
    
    $bw.Write([byte]2)
    $bw.Write([System.Text.Encoding]::ASCII.GetBytes("CD001"))
    $bw.Write([byte]1)
    $bw.Write([byte]0)
    
    # System identifier
    $sysId = [System.Text.Encoding]::ASCII.GetBytes("JOLIET".PadRight(32))
    $bw.Write($sysId)
    
    # Volume identifier (UCS-2)
    $volId = New-Object byte[] 32
    for ($i = 0; $i -lt [Math]::Min($VolumeName.Length, 16); $i++) {
        $c = [int][char]$VolumeName[$i]
        $volId[$i * 2] = [byte]($c -shr 8)
        $volId[$i * 2 + 1] = [byte]$c
    }
    $bw.Write($volId)
    
    $bw.Write((New-Object byte[] 8))
    Write-BothEndian32 $volumeSpaceSize
    
    # Escape sequences
    $esc = New-Object byte[] 32
    $esc[0] = 0x25; $esc[1] = 0x2F; $esc[2] = 0x45
    $bw.Write($esc)
    
    Write-BothEndian16 1
    Write-BothEndian16 1
    Write-BothEndian16 $SectorSize
    Write-BothEndian32 $jolietPathTableSize
    Write-LE32 $jolietPathTableLSector
    Write-LE32 0
    Write-BE32 $jolietPathTableMSector
    Write-BE32 0
    
    # Root directory record
    $jRootLoc = $jolietDirLocations[1]
    $jRootSize = $jolietDirSectors[1] * $SectorSize
    $bw.Write([byte]34)
    $bw.Write([byte]0)
    Write-BothEndian32 $jRootLoc
    Write-BothEndian32 $jRootSize
    foreach ($b in $date) { $bw.Write([byte]$b) }
    $bw.Write([byte]2)
    $bw.Write([byte]0)
    $bw.Write([byte]0)
    Write-BothEndian16 1
    $bw.Write([byte]1)
    $bw.Write([byte]0)
    $bw.Write((New-Object byte[] ($SectorSize - 156 - 34)))  # FIX: Corrected exact padding length
}

# --- Volume Descriptor Set Terminator ---
$vdstStart = if (-not $NoJoliet) { if ($EnableBoot) { 19 } else { 18 } } else { if ($EnableBoot) { 18 } else { 17 } }
$isoFileStream.Position = $vdstStart * $SectorSize
$bw.Write([byte]255)
$bw.Write([System.Text.Encoding]::ASCII.GetBytes("CD001"))
$bw.Write([byte]1)
$bw.Write((New-Object byte[] ($SectorSize - 7)))

# --- Boot Catalog ---
if ($EnableBoot) {
    $isoFileStream.Position = $bootCatalogSector * $SectorSize
    
    # Validation Entry (32 bytes per El Torito specification)
    # Offset 0: Header ID (0x01 = validation entry)
    # Offset 1: Platform ID (0x00 = x86)
    # Offset 2-27: Reserved (26 bytes)
    # Offset 28-29: Checksum (little-endian)
    # Offset 30-31: Key bytes (0x55, 0xAA)
    $val = New-Object byte[] 32
    $val[0] = 0x01  # Header ID
    $val[1] = 0x00  # Platform ID (x86)
    $val[30] = 0x55  # Key byte 1
    $val[31] = 0xAA  # Key byte 2
    # Calculate checksum (sum of all 16-bit little-endian words must equal 0)
    # Sum offsets 0-27 (14 words) + offsets 30-31 (1 word = 0xAA55)
    $checksum = 0
    for ($i = 0; $i -lt 28; $i += 2) {
        $checksum += $val[$i] + ($val[$i + 1] -shl 8)
    }
    # Add the key bytes at offset 30-31 (little-endian: 0xAA55)
    $checksum += 0xAA55
    # Checksum is the value that makes total sum = 0 (mod 0x10000)
    $checksum = (0x10000 - ($checksum -band 0xFFFF)) -band 0xFFFF
    # Write checksum as little-endian at offset 28-29
    $val[28] = [byte]($checksum -band 0xFF)
    $val[29] = [byte](($checksum -shr 8) -band 0xFF)
    $bw.Write($val)
    
    # Default entry
    # Boot media types:
    # 0x00 = No emulation (load boot code directly)
    # 0x01 = 1.2MB floppy (1228800 bytes)
    # 0x02 = 1.44MB floppy (1474560 bytes)
    # 0x03 = 2.88MB floppy (2949120 bytes)
    # 0x04 = Hard disk
    
    # Determine boot media type based on -BootEmulation parameter
    # For BootFile mode: Default to no-emulation, but allow override via -BootEmulation
    # For BootImage mode: Auto-detect by size, or use explicit -BootEmulation setting
    # For SourceIso mode: Use inherited boot media type from source
    
    # Check if we have inherited boot configuration from SourceIso
    if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot -and $BootMediaType -ne $null) {
        # Use inherited boot media type from source ISO
        $bootMediaType = $BootMediaType
        if ($bootMediaType -eq 0) {
            # No emulation mode
            $biosSectorCount = 4  # Default for no-emulation
        } else {
            # Floppy or HD emulation - BIOS loads only boot sector
            $biosSectorCount = 1
        }
        $bootImageSize = if ($BootImageData -ne $null) { $BootImageData.Length } else { 0 }
        Write-Host "  Using inherited boot media type: $bootMediaType (sector count: $biosSectorCount)"
    } else {
        # Get the boot image size (for BootFile mode, we need to find the file size)
        $bootImageSize = 0
        if ($BootFileMode) {
            # For BootFile mode, get the size from the file that will be embedded
            if ($bootFileData -ne $null) {
                $bootImageSize = $bootFileData.Length
            }
        } elseif ($BootImageData -ne $null) {
            $bootImageSize = $BootImageData.Length
        }
        
        # Determine emulation mode based on -BootEmulation parameter
        if ($BootEmulation -eq "None") {
        # Explicit no-emulation mode
        $bootMediaType = 0x00
        if ($BootFileMode) {
            $biosSectorCount = 4   # For ISOLINUX-style boot loaders
        } else {
            $biosSectorCount = [Math]::Max(1, [Math]::Ceiling($bootImageSize / 512.0))
        }
        Write-Host "  Using no-emulation mode (sector count: $biosSectorCount)"
    } elseif ($BootEmulation -eq "Floppy144") {
        # 1.44MB floppy emulation
        $bootMediaType = 0x02
        $biosSectorCount = 1   # BIOS loads only boot sector for floppy emulation
        Write-Host "  Using 1.44MB floppy emulation mode (sector count: 1)"
    } elseif ($BootEmulation -eq "Floppy288") {
        # 2.88MB floppy emulation
        $bootMediaType = 0x03
        $biosSectorCount = 1
        Write-Host "  Using 2.88MB floppy emulation mode (sector count: 1)"
    } elseif ($BootEmulation -eq "Floppy12") {
        # 1.2MB floppy emulation
        $bootMediaType = 0x01
        $biosSectorCount = 1
        Write-Host "  Using 1.2MB floppy emulation mode (sector count: 1)"
    } else {
        # Auto mode: Detect based on size or mode
        if ($BootFileMode) {
            # BootFile mode: Default to no-emulation for ISOLINUX-style boot loaders
            # But if the file size matches a floppy, use floppy emulation
            if ($bootImageSize -eq 1474560) {
                $bootMediaType = 0x02  # 1.44MB floppy
                $biosSectorCount = 1
                Write-Host "  Auto-detected 1.44MB floppy emulation mode (sector count: 1)"
            } elseif ($bootImageSize -eq 1228800) {
                $bootMediaType = 0x01  # 1.2MB floppy
                $biosSectorCount = 1
                Write-Host "  Auto-detected 1.2MB floppy emulation mode (sector count: 1)"
            } elseif ($bootImageSize -eq 2949120) {
                $bootMediaType = 0x03  # 2.88MB floppy
                $biosSectorCount = 1
                Write-Host "  Auto-detected 2.88MB floppy emulation mode (sector count: 1)"
            } else {
                # Default: no-emulation for ISOLINUX-style boot loaders
                $bootMediaType = 0x00
                $biosSectorCount = 4   # Load first 2048 bytes (1 CD sector)
                Write-Host "  Using no-emulation mode for boot file (sector count: 4)"
            }
        } else {
            # BootImage mode: Auto-detect based on image size
            if ($bootImageSize -eq 1474560) {
                $bootMediaType = 0x02  # 1.44MB floppy
                $biosSectorCount = 1
                Write-Host "  Auto-detected 1.44MB floppy emulation mode (sector count: 1)"
            } elseif ($bootImageSize -eq 1228800) {
                $bootMediaType = 0x01  # 1.2MB floppy
                $biosSectorCount = 1
                Write-Host "  Auto-detected 1.2MB floppy emulation mode (sector count: 1)"
            } elseif ($bootImageSize -eq 2949120) {
                $bootMediaType = 0x03  # 2.88MB floppy
                $biosSectorCount = 1
                Write-Host "  Auto-detected 2.88MB floppy emulation mode (sector count: 1)"
            } else {
                $bootMediaType = 0x00  # No emulation
                $biosSectorCount = [Math]::Max(1, [Math]::Ceiling($bootImageSize / 512.0))
                Write-Host "  Using no-emulation mode (sector count: $biosSectorCount)"
            }
        }
    }
    }  # End of else block for non-SourceIso boot media type detection
    
    # Default Entry (32 bytes per El Torito specification)
    # Offset 0: Boot indicator (0x88 = bootable)
    # Offset 1: Boot media type
    # Offset 2-3: Load segment (0 = default 0x7C0)
    # Offset 4: System type (0)
    # Offset 5: Unused
    # Offset 6-7: Sector count (in 512-byte sectors)
    # Offset 8-11: Load RBA (LBA of boot image)
    # Offset 12-31: Unused
    $def = New-Object byte[] 32
    $def[0] = 0x88  # Boot indicator
    $def[1] = $bootMediaType
    $def[6] = [byte]($biosSectorCount -band 0xFF)
    $def[7] = [byte](($biosSectorCount -shr 8) -band 0xFF)
    $def[8] = [byte]($bootImageSector -band 0xFF)
    $def[9] = [byte](($bootImageSector -shr 8) -band 0xFF)
    $def[10] = [byte](($bootImageSector -shr 16) -band 0xFF)
    $def[11] = [byte](($bootImageSector -shr 24) -band 0xFF)
    $bw.Write($def)
    # Padding: SectorSize - 32 (validation) - 32 (default entry) = SectorSize - 64
    $bw.Write((New-Object byte[] ($SectorSize - 64)))
    
    # Boot image (only for external/embedded boot images, not for BootFile mode)
    # For SourceIso with no-emulation boot, the boot image IS a file in the directory tree,
    # so we don't write it separately - the file data will be written in the file data section
    if (-not $BootFileMode) {
        if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot -and $SourceIsoMetadata.BootMediaType -eq 0) {
            # No-emulation boot from SourceIso - boot image is a file, don't write separately
            Write-Host "  Boot image is a file in the ISO, not writing separately"
        } else {
            $isoFileStream.Position = $bootImageSector * $SectorSize
            $bw.Write($BootImageData)
            $bootRem = $BootImageData.Length % $SectorSize
            if ($bootRem -gt 0) { $bw.Write((New-Object byte[] ($SectorSize - $bootRem))) }
        }
    }
}

# --- ISO 9660 Path Table L ---
# FIX: Use sorted list for proper path table ordering per ISO 9660 spec 7.9.2
$isoFileStream.Position = $isoPathTableLSector * $SectorSize
foreach ($dir in $pathTableDirectories) {
    $loc = $isoDirLocations[$dir.Index]
    $parent = if ($dir.Level -eq 1) { 1 } else { $dir.ParentIndex }
    
    if ($dir.Level -eq 1) {
        $bw.Write([byte]1)      # LEN_DI
        $bw.Write([byte]0)      # Extended attributes
        Write-LE32 $loc         # Location
        Write-LE16 $parent      # Parent
        $bw.Write([byte]0)      # File ID
        $bw.Write([byte]0)      # Padding
    } else {
        $name = Get-MangledName -Item $dir -IsFile $false
        $bw.Write([byte]$name.Length)
        $bw.Write([byte]0)
        Write-LE32 $loc
        Write-LE16 $parent
        foreach ($c in $name.ToCharArray()) { $bw.Write([byte]$c) }
        if ($name.Length % 2 -eq 1) { $bw.Write([byte]0) }
    }
}
Pad-Sector

# --- ISO 9660 Path Table M ---
# FIX: Use sorted list for proper path table ordering per ISO 9660 spec 7.9.2
$isoFileStream.Position = $isoPathTableMSector * $SectorSize
foreach ($dir in $pathTableDirectories) {
    $loc = $isoDirLocations[$dir.Index]
    $parent = if ($dir.Level -eq 1) { 1 } else { $dir.ParentIndex }
    
    if ($dir.Level -eq 1) {
        $bw.Write([byte]1)
        $bw.Write([byte]0)
        Write-BE32 $loc
        Write-BE16 $parent
        $bw.Write([byte]0)
        $bw.Write([byte]0)
    } else {
        $name = Get-MangledName -Item $dir -IsFile $false
        $bw.Write([byte]$name.Length)
        $bw.Write([byte]0)
        Write-BE32 $loc
        Write-BE16 $parent
        foreach ($c in $name.ToCharArray()) { $bw.Write([byte]$c) }
        if ($name.Length % 2 -eq 1) { $bw.Write([byte]0) }
    }
}
Pad-Sector

# --- Joliet Path Tables ---
if (-not $NoJoliet) {
    # Path Table L
    # FIX: Use sorted list for proper path table ordering per ISO 9660 spec 7.9.2
    $isoFileStream.Position = $jolietPathTableLSector * $SectorSize
    foreach ($dir in $pathTableDirectories) {
        $loc = $jolietDirLocations[$dir.Index]
        $parent = if ($dir.Level -eq 1) { 1 } else { $dir.ParentIndex }
        
        if ($dir.Level -eq 1) {
            $bw.Write([byte]1)
            $bw.Write([byte]0)
            Write-LE32 $loc
            Write-LE16 $parent
            $bw.Write([byte]0)
            $bw.Write([byte]0)
        } else {
            $name = Get-JolietName -Name $dir.Name
            $fiLen = $name.Length * 2
            $bw.Write([byte]$fiLen)
            $bw.Write([byte]0)
            Write-LE32 $loc
            Write-LE16 $parent
            foreach ($c in $name.ToCharArray()) {
                $code = [int][char]$c
                $bw.Write([byte]($code -shr 8))
                $bw.Write([byte]$code)
            }
            if ($fiLen % 2 -eq 1) { $bw.Write([byte]0) }
        }
    }
    Pad-Sector
    
    # Path Table M
    # FIX: Use sorted list for proper path table ordering per ISO 9660 spec 7.9.2
    $isoFileStream.Position = $jolietPathTableMSector * $SectorSize
    foreach ($dir in $pathTableDirectories) {
        $loc = $jolietDirLocations[$dir.Index]
        $parent = if ($dir.Level -eq 1) { 1 } else { $dir.ParentIndex }
        
        if ($dir.Level -eq 1) {
            $bw.Write([byte]1)
            $bw.Write([byte]0)
            Write-BE32 $loc
            Write-BE16 $parent
            $bw.Write([byte]0)
            $bw.Write([byte]0)
        } else {
            $name = Get-JolietName -Name $dir.Name
            $fiLen = $name.Length * 2
            $bw.Write([byte]$fiLen)
            $bw.Write([byte]0)
            Write-BE32 $loc
            Write-BE16 $parent
            foreach ($c in $name.ToCharArray()) {
                $code = [int][char]$c
                $bw.Write([byte]($code -shr 8))
                $bw.Write([byte]$code)
            }
            if ($fiLen % 2 -eq 1) { $bw.Write([byte]0) }
        }
    }
    Pad-Sector
}

# --- ISO 9660 Directories ---
foreach ($dir in $directories) {
    [long]$loc = $isoDirLocations[$dir.Index]
    [long]$size = [long]$isoDirSectors[$dir.Index] * [long]$SectorSize
    $isoFileStream.Position = $loc * $SectorSize
    
    # Track sector offset for boundary checking
    # ISO 9660 requires directory records NOT to cross 2048-byte sector boundaries
    $sectorOffset = 0
    
    # Get directory item for timestamps (for Rock Ridge TF record)
    # For SourceIso mode, directories don't have filesystem paths
    $dirItem = $null
    if (-not ($dir.PSObject.Properties.Match('IsFromSourceIso').Count -gt 0 -and $dir.IsFromSourceIso)) {
        if ($dir.FullPath -and (Test-Path $dir.FullPath -ErrorAction SilentlyContinue)) {
            $dirItem = Get-Item -LiteralPath $dir.FullPath -ErrorAction SilentlyContinue
        }
    }
    
    # . entry (directory record for itself)
    # When Rock Ridge is enabled, we need to add System Use field
    if ($EnableRockRidge) {
        # Note: For SourceIso mode, we regenerate Rock Ridge data instead of using preserved SystemUse
        # because the preserved data may contain CE (Continuation Entry) records pointing to
        # sectors that are no longer valid in the new ISO layout.
        
        # Calculate record size with Rock Ridge System Use
        # Root directory gets CE record pointing to ER continuation sector
        $suLen = if ($dir.Level -eq 1) {
            Get-RockRidgeSystemUseLength -Name $dir.Name -IsDirectory $true -IncludeSP $true -IncludeCE $true
        } else {
            Get-RockRidgeSystemUseLength -Name $dir.Name -IsDirectory $true -IncludeSP $false -IncludeCE $false
        }
        # For . entry: 33 bytes header + 1 byte file ID (0x00) + System Use
        # No padding needed since file ID length is odd (1)
        $recSize = 33 + 1 + $suLen
        if ($recSize % 2 -eq 1) { $recSize++ }  # Record must be even
        
        # Check for sector boundary crossing - pad if needed
        if ($sectorOffset + $recSize -gt $SectorSize) {
            $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
            $sectorOffset = 0
        }
        $sectorOffset += $recSize
        
        $bw.Write([byte]$recSize); $bw.Write([byte]0)
        Write-BothEndian32 $loc; Write-BothEndian32 $size
        foreach ($b in $date) { $bw.Write([byte]$b) }
        $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)  # Flags: directory
        Write-BothEndian16 1; $bw.Write([byte]1); $bw.Write([byte]0)  # LEN_FI=1, File ID=0x00
        
        # Write Rock Ridge System Use for . entry
        # Root directory gets CE record pointing to ER continuation sector
        # Calculate available space for System Use (record size - header - filename)
        $maxSuLenForDot = 255 - 34  # 34 bytes for . entry header (33 + 1 for filename)
        $suBytes = if ($dir.Level -eq 1) {
            # Calculate ER record length for CE record
            $erRecord = New-RockRidgeERRecord
            Get-RockRidgeSystemUse -Name $dir.Name -IsDirectory $true -FileItem $dirItem -IncludeSP $true -CESector $rrExtensionSector -CEOffset 0 -CELength $erRecord.Length -MaxAvailable $maxSuLenForDot
        } else {
            Get-RockRidgeSystemUse -Name $dir.Name -IsDirectory $true -FileItem $dirItem -IncludeSP $false -MaxAvailable $maxSuLenForDot
        }
        # Write each byte individually to ensure they're all written
        foreach ($b in $suBytes) {
            $bw.Write([byte]$b)
        }
        # Pad to even length if needed
        if ($suBytes.Length % 2 -eq 1) { $bw.Write([byte]0) }
    } else {
        # Standard ISO 9660 . entry (34 bytes)
        # Check for sector boundary crossing - pad if needed
        if ($sectorOffset + 34 -gt $SectorSize) {
            $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
            $sectorOffset = 0
        }
        $sectorOffset += 34
        
        $bw.Write([byte]34); $bw.Write([byte]0)
        Write-BothEndian32 $loc; Write-BothEndian32 $size
        foreach ($b in $date) { $bw.Write([byte]$b) }
        $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
        Write-BothEndian16 1; $bw.Write([byte]1); $bw.Write([byte]0)
    }
    
    # .. entry (directory record for parent)
    $parentLoc = if ($dir.Level -eq 1) { $loc } else { $isoDirLocations[$dir.ParentIndex] }
    $parentSize = if ($dir.Level -eq 1) { $size } else { $isoDirSectors[$dir.ParentIndex] * $SectorSize }
    $parentItem = if ($dir.Level -eq 1) { $dirItem } else {
        $parentDir = $directories | Where-Object { $_.Index -eq $dir.ParentIndex }
        if ($parentDir -and $parentDir.FullPath -and (Test-Path $parentDir.FullPath -ErrorAction SilentlyContinue)) {
            Get-Item -LiteralPath $parentDir.FullPath -ErrorAction SilentlyContinue
        } else { $null }
    }
    
    if ($EnableRockRidge) {
        # Calculate record size with Rock Ridge System Use for ..
        $suLenDotDot = Get-RockRidgeSystemUseLength -Name "" -IsDirectory $true -IncludeSP $false
        # For .. entry: 33 bytes header + 1 byte file ID (0x01) + System Use
        $recSizeDotDot = 33 + 1 + $suLenDotDot
        if ($recSizeDotDot % 2 -eq 1) { $recSizeDotDot++ }
        
        # Check for sector boundary crossing - pad if needed
        if ($sectorOffset + $recSizeDotDot -gt $SectorSize) {
            $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
            $sectorOffset = 0
        }
        $sectorOffset += $recSizeDotDot
        
        $bw.Write([byte]$recSizeDotDot); $bw.Write([byte]0)
        Write-BothEndian32 $parentLoc; Write-BothEndian32 $parentSize
        foreach ($b in $date) { $bw.Write([byte]$b) }
        $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
        Write-BothEndian16 1; $bw.Write([byte]1); $bw.Write([byte]1)  # LEN_FI=1, File ID=0x01
        
        # Write Rock Ridge System Use for .. entry (no SP record)
        $maxSuLenForDotDot = 255 - 34  # 34 bytes for .. entry header (33 + 1 for filename)
        $suBytesDotDot = Get-RockRidgeSystemUse -Name "" -IsDirectory $true -FileItem $parentItem -IncludeSP $false -MaxAvailable $maxSuLenForDotDot
        foreach ($b in $suBytesDotDot) { $bw.Write([byte]$b) }
        if ($suBytesDotDot.Length % 2 -eq 1) { $bw.Write([byte]0) }
    } else {
        # Standard ISO 9660 .. entry (34 bytes)
        # Check for sector boundary crossing - pad if needed
        if ($sectorOffset + 34 -gt $SectorSize) {
            $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
            $sectorOffset = 0
        }
        $sectorOffset += 34
        
        $bw.Write([byte]34); $bw.Write([byte]0)
        Write-BothEndian32 $parentLoc; Write-BothEndian32 $parentSize
        foreach ($b in $date) { $bw.Write([byte]$b) }
        $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
        Write-BothEndian16 1; $bw.Write([byte]1); $bw.Write([byte]1)
    }
    
    # Child directories (use mangled names for collision handling)
    foreach ($child in $dir.Children) {
        $childLoc = $isoDirLocations[$child.Index]
        $childSize = $isoDirSectors[$child.Index] * $SectorSize
        $childName = Get-MangledName -Item $child -IsFile $false
        # For SourceIso mode, child directories don't have filesystem paths
        $childItem = $null
        if (-not ($child.PSObject.Properties.Match('IsFromSourceIso').Count -gt 0 -and $child.IsFromSourceIso)) {
            if ($child.FullPath -and (Test-Path $child.FullPath -ErrorAction SilentlyContinue)) {
                $childItem = Get-Item -LiteralPath $child.FullPath -ErrorAction SilentlyContinue
            }
        }
        
        if ($EnableRockRidge) {
            # Note: For SourceIso mode, we regenerate Rock Ridge data instead of using preserved SystemUse
            # because the preserved data may contain CE (Continuation Entry) records pointing to
            # sectors that are no longer valid in the new ISO layout.
            
            # Calculate record size with Rock Ridge System Use
            # Directory record: 33 bytes header + LEN_FI + padding + System Use
            # IMPORTANT: ISO 9660 directory records are limited to 255 bytes
            $recSize = 33 + $childName.Length
            if ($childName.Length % 2 -eq 0) { $recSize++ }  # Padding after filename (if even length)
            $maxSuLen = 253 - $recSize  # Use 253 instead of 255 to leave room for padding byte
            $suLen = Get-RockRidgeSystemUseLength -Name $child.Name -IsDirectory $true -IncludeSP $false -MaxAvailable $maxSuLen
            $recSize += $suLen
            if ($recSize % 2 -eq 1) { $recSize++ }  # Record must be even
            # Cap at 254 (max even value under 255)
            if ($recSize -gt 254) { $recSize = 254 }
            
            # Check for sector boundary crossing - pad if needed
            if ($sectorOffset + $recSize -gt $SectorSize) {
                $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
                $sectorOffset = 0
            }
            $sectorOffset += $recSize
            
            $bw.Write([byte]$recSize); $bw.Write([byte]0)
            Write-BothEndian32 $childLoc; Write-BothEndian32 $childSize
            foreach ($b in $date) { $bw.Write([byte]$b) }
            $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)  # Flags: directory
            Write-BothEndian16 1; $bw.Write([byte]$childName.Length)
            foreach ($c in $childName.ToCharArray()) { $bw.Write([byte]$c) }
            if ($childName.Length % 2 -eq 0) { $bw.Write([byte]0) }  # Padding after filename
            
            # Write Rock Ridge System Use - limit name length to fit within record
            # Fixed overhead: RR(5) + PX(44) + TF(19) = 68, plus NM header(5) = 73 total
            $maxNameLen = [Math]::Max(0, $maxSuLen - 73)
            $suBytes = Get-RockRidgeSystemUse -Name $child.Name -IsDirectory $true -FileItem $childItem -IncludeSP $false -MaxNameLen $maxNameLen -MaxAvailable $maxSuLen
            foreach ($b in $suBytes) { $bw.Write([byte]$b) }
            if ($suBytes.Length % 2 -eq 1) { $bw.Write([byte]0) }
        } else {
            $recSize = 33 + $childName.Length
            if ($childName.Length % 2 -eq 0) { $recSize++ }
            if ($recSize % 2 -eq 1) { $recSize++ }
            
            # Check for sector boundary crossing - pad if needed
            if ($sectorOffset + $recSize -gt $SectorSize) {
                $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
                $sectorOffset = 0
            }
            $sectorOffset += $recSize
            
            $bw.Write([byte]$recSize); $bw.Write([byte]0)
            Write-BothEndian32 $childLoc; Write-BothEndian32 $childSize
            foreach ($b in $date) { $bw.Write([byte]$b) }
            $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
            Write-BothEndian16 1; $bw.Write([byte]$childName.Length)
            foreach ($c in $childName.ToCharArray()) { $bw.Write([byte]$c) }
            if ($childName.Length % 2 -eq 0) { $bw.Write([byte]0) }
        }
    }
    
    # Files (use mangled names for collision handling)
    foreach ($file in $dir.Files) {
        $fileLoc = $fileLocations[$file.FullPath]
        $fileName = Get-MangledName -Item $file -IsFile $true
        # For SourceIso mode, files don't have filesystem paths
        $fileItem = $null
        if (-not ($file.PSObject.Properties.Match('IsFromSourceIso').Count -gt 0 -and $file.IsFromSourceIso)) {
            if ($file.FullPath -and (Test-Path $file.FullPath -ErrorAction SilentlyContinue)) {
                $fileItem = Get-Item -LiteralPath $file.FullPath -ErrorAction SilentlyContinue
            }
        }
        
        if ($EnableRockRidge) {
            # Note: For SourceIso mode, we regenerate Rock Ridge data instead of using preserved SystemUse
            # because the preserved data may contain CE (Continuation Entry) records pointing to
            # sectors that are no longer valid in the new ISO layout.
            
            # Calculate record size with Rock Ridge System Use
            # Directory record: 33 bytes header + LEN_FI + padding + System Use
            # IMPORTANT: ISO 9660 directory records are limited to 255 bytes
            $recSize = 33 + $fileName.Length
            if ($fileName.Length % 2 -eq 0) { $recSize++ }  # Padding after filename (if even length)
            $maxSuLen = 253 - $recSize  # Use 253 instead of 255 to leave room for padding byte
            $suLen = Get-RockRidgeSystemUseLength -Name $file.Name -IsDirectory $false -IncludeSP $false -MaxAvailable $maxSuLen
            $recSize += $suLen
            if ($recSize % 2 -eq 1) { $recSize++ }  # Record must be even
            # Cap at 254 (max even value under 255)
            if ($recSize -gt 254) { $recSize = 254 }
            
            # Check for sector boundary crossing - pad if needed
            if ($sectorOffset + $recSize -gt $SectorSize) {
                $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
                $sectorOffset = 0
            }
            $sectorOffset += $recSize
            
            $bw.Write([byte]$recSize); $bw.Write([byte]0)
            Write-BothEndian32 $fileLoc; Write-BothEndian32 $file.Length
            foreach ($b in $date) { $bw.Write([byte]$b) }
            $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)  # Flags: file
            Write-BothEndian16 1; $bw.Write([byte]$fileName.Length)
            foreach ($c in $fileName.ToCharArray()) { $bw.Write([byte]$c) }
            if ($fileName.Length % 2 -eq 0) { $bw.Write([byte]0) }  # Padding after filename
            
            # Write Rock Ridge System Use - limit name length to fit within record
            # Fixed overhead: RR(5) + PX(44) + TF(19) = 68, plus NM header(5) = 73 total
            $maxNameLen = [Math]::Max(0, $maxSuLen - 73)
            $suBytes = Get-RockRidgeSystemUse -Name $file.Name -IsDirectory $false -FileItem $fileItem -IncludeSP $false -MaxNameLen $maxNameLen -MaxAvailable $maxSuLen
            foreach ($b in $suBytes) { $bw.Write([byte]$b) }
            if ($suBytes.Length % 2 -eq 1) { $bw.Write([byte]0) }
        } else {
            $recSize = 33 + $fileName.Length
            if ($fileName.Length % 2 -eq 0) { $recSize++ }
            if ($recSize % 2 -eq 1) { $recSize++ }
            
            # Check for sector boundary crossing - pad if needed
            if ($sectorOffset + $recSize -gt $SectorSize) {
                $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
                $sectorOffset = 0
            }
            $sectorOffset += $recSize
            
            $bw.Write([byte]$recSize); $bw.Write([byte]0)
            Write-BothEndian32 $fileLoc; Write-BothEndian32 $file.Length
            foreach ($b in $date) { $bw.Write([byte]$b) }
            $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
            Write-BothEndian16 1; $bw.Write([byte]$fileName.Length)
            foreach ($c in $fileName.ToCharArray()) { $bw.Write([byte]$c) }
            if ($fileName.Length % 2 -eq 0) { $bw.Write([byte]0) }
        }
    }
    
    Pad-Sector
}

# --- Rock Ridge Extension Record (ER) in Continuation Sector ---
if ($EnableRockRidge -and $rrExtensionSector -gt 0) {
    $isoFileStream.Position = $rrExtensionSector * $SectorSize
    Write-Host "Writing Rock Ridge ER record at sector $rrExtensionSector"
    
    # Write the ER record at the start of the continuation sector
    $erRecord = New-RockRidgeERRecord
    foreach ($b in $erRecord) {
        $bw.Write([byte]$b)
    }
    
    # Pad the rest of the sector with zeros
    $erPadding = $SectorSize - $erRecord.Length
    if ($erPadding -gt 0) {
        $bw.Write((New-Object byte[] $erPadding))
    }
}

# --- Joliet Directories ---
if (-not $NoJoliet) {
    foreach ($dir in $directories) {
        [long]$loc = $jolietDirLocations[$dir.Index]
        [long]$size = [long]$jolietDirSectors[$dir.Index] * [long]$SectorSize
        $isoFileStream.Position = $loc * $SectorSize
        
        # Track sector offset for boundary checking
        # ISO 9660 requires directory records NOT to cross 2048-byte sector boundaries
        $sectorOffset = 0
        
        # . entry (34 bytes for Joliet)
        # Check for sector boundary crossing - pad if needed
        if ($sectorOffset + 34 -gt $SectorSize) {
            $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
            $sectorOffset = 0
        }
        $sectorOffset += 34
        
        $bw.Write([byte]34); $bw.Write([byte]0)
        Write-BothEndian32 $loc; Write-BothEndian32 $size
        foreach ($b in $date) { $bw.Write([byte]$b) }
        $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
        Write-BothEndian16 1; $bw.Write([byte]1); $bw.Write([byte]0)
        
        # .. entry (34 bytes for Joliet)
        $parentLoc = if ($dir.Level -eq 1) { $loc } else { $jolietDirLocations[$dir.ParentIndex] }
        $parentSize = if ($dir.Level -eq 1) { $size } else { $jolietDirSectors[$dir.ParentIndex] * $SectorSize }
        
        # Check for sector boundary crossing - pad if needed
        if ($sectorOffset + 34 -gt $SectorSize) {
            $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
            $sectorOffset = 0
        }
        $sectorOffset += 34
        
        $bw.Write([byte]34); $bw.Write([byte]0)
        Write-BothEndian32 $parentLoc; Write-BothEndian32 $parentSize
        foreach ($b in $date) { $bw.Write([byte]$b) }
        $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
        Write-BothEndian16 1; $bw.Write([byte]1); $bw.Write([byte]1)
        
        # Child directories
        foreach ($child in $dir.Children) {
            $childLoc = $jolietDirLocations[$child.Index]
            $childSize = $jolietDirSectors[$child.Index] * $SectorSize
            $childName = Get-JolietName -Name $child.Name
            $fiLen = $childName.Length * 2
            $recSize = 33 + $fiLen
            if ($fiLen % 2 -eq 0) { $recSize++ }
            if ($recSize % 2 -eq 1) { $recSize++ }
            
            # Check for sector boundary crossing - pad if needed
            if ($sectorOffset + $recSize -gt $SectorSize) {
                $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
                $sectorOffset = 0
            }
            $sectorOffset += $recSize
            
            $bw.Write([byte]$recSize); $bw.Write([byte]0)
            Write-BothEndian32 $childLoc; Write-BothEndian32 $childSize
            foreach ($b in $date) { $bw.Write([byte]$b) }
            $bw.Write([byte]2); $bw.Write([byte]0); $bw.Write([byte]0)
            Write-BothEndian16 1; $bw.Write([byte]$fiLen)
            foreach ($c in $childName.ToCharArray()) {
                $code = [int][char]$c
                $bw.Write([byte]($code -shr 8))
                $bw.Write([byte]$code)
            }
            if ($fiLen % 2 -eq 0) { $bw.Write([byte]0) }
        }
        
        # Files
        foreach ($file in $dir.Files) {
            $fileLoc = $fileLocations[$file.FullPath]
            $fileName = Get-JolietName -Name $file.Name
            $fiLen = $fileName.Length * 2
            $recSize = 33 + $fiLen
            if ($fiLen % 2 -eq 0) { $recSize++ }
            if ($recSize % 2 -eq 1) { $recSize++ }
            
            # Check for sector boundary crossing - pad if needed
            if ($sectorOffset + $recSize -gt $SectorSize) {
                $bw.Write((New-Object byte[] ($SectorSize - $sectorOffset)))
                $sectorOffset = 0
            }
            $sectorOffset += $recSize
            
            $bw.Write([byte]$recSize); $bw.Write([byte]0)
            Write-BothEndian32 $fileLoc; Write-BothEndian32 $file.Length
            foreach ($b in $date) { $bw.Write([byte]$b) }
            $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
            Write-BothEndian16 1; $bw.Write([byte]$fiLen)
            foreach ($c in $fileName.ToCharArray()) {
                $code = [int][char]$c
                $bw.Write([byte]($code -shr 8))
                $bw.Write([byte]$code)
            }
            if ($fiLen % 2 -eq 0) { $bw.Write([byte]0) }
        }
        
        Pad-Sector
    }
}

# --- File Data ---
# Use 1MB buffer for streaming copies (handles files > 2GB)
$copyBufferSize = 1MB
$copyBuffer = New-Object byte[] $copyBufferSize

foreach ($dir in $directories) {
    foreach ($file in $dir.Files) {
        $fileLoc = $fileLocations[$file.FullPath]
        $filePos = [long]$fileLoc * [long]$SectorSize
        
        # Seek to file position (use long multiplication to avoid overflow)
        $isoFileStream.Seek($filePos, 'Begin') | Out-Null
        
        # Check if file is from source ISO (streaming copy) or filesystem
        if ($file.PSObject.Properties.Match('IsFromSourceIso').Count -gt 0 -and $file.IsFromSourceIso) {
            # Streaming copy from source ISO
            $sourceSector = $file.SourceSector
            $sourceOffset = [long]$sourceSector * [long]$SectorSize
            
            # Validate source ISO stream and offset
            if ($SourceIsoStream -and $sourceOffset -ge 0) {
                $SourceIsoStream.Seek($sourceOffset, 'Begin') | Out-Null
                
                # Stream copy in chunks to handle large files
                $remaining = $file.Length
                $totalRead = 0
                while ($remaining -gt 0) {
                    $toRead = [Math]::Min($remaining, $copyBufferSize)
                    $bytesRead = $SourceIsoStream.Read($copyBuffer, 0, $toRead)
                    if ($bytesRead -le 0) { break }
                    $bw.Write($copyBuffer, 0, $bytesRead)
                    $totalRead += $bytesRead
                    $remaining -= $bytesRead
                }
                
                if ($totalRead -eq $file.Length) {
                    Write-Verbose "Copied from source ISO: $($file.Name) ($($file.Length) bytes from sector $sourceSector)"
                } else {
                    Write-Warning "Short read from source ISO: $($file.Name) - expected $($file.Length), got $totalRead"
                }
            } else {
                Write-Warning "Cannot copy from source ISO: $($file.Name) - stream unavailable or offset invalid"
                # Write zeros as placeholder (in chunks for large files)
                $remaining = $file.Length
                while ($remaining -gt 0) {
                    $toWrite = [Math]::Min($remaining, $copyBufferSize)
                    $bw.Write($copyBuffer, 0, $toWrite)
                    $remaining -= $toWrite
                }
            }
        } else {
            # Read from filesystem (stream for large files)
            if ($file.FullPath -and (Test-Path $file.FullPath -ErrorAction SilentlyContinue)) {
                if ($file.Length -gt 100MB) {
                    # Stream large files
                    $fileStream = [System.IO.File]::OpenRead($file.FullPath)
                    try {
                        $remaining = $file.Length
                        while ($remaining -gt 0) {
                            $toRead = [Math]::Min($remaining, $copyBufferSize)
                            $bytesRead = $fileStream.Read($copyBuffer, 0, $toRead)
                            if ($bytesRead -le 0) { break }
                            $bw.Write($copyBuffer, 0, $bytesRead)
                            $remaining -= $bytesRead
                        }
                    } finally {
                        $fileStream.Close()
                    }
                } else {
                    $fileBytes = [System.IO.File]::ReadAllBytes($file.FullPath)
                    $bw.Write($fileBytes)
                }
            } else {
                Write-Warning "File not found: $($file.FullPath) - writing zeros"
                # Write zeros in chunks
                $remaining = $file.Length
                while ($remaining -gt 0) {
                    $toWrite = [Math]::Min($remaining, $copyBufferSize)
                    $bw.Write($copyBuffer, 0, $toWrite)
                    $remaining -= $toWrite
                }
            }
        }
        
        $fileRem = $file.Length % $SectorSize
        if ($fileRem -gt 0) { $bw.Write((New-Object byte[] ($SectorSize - $fileRem))) }
    }
}

# --- Boot Info Table Patching (for ISOLINUX/SYSLINUX compatibility) ---
# ISOLINUX requires a 56-byte boot info table patched at offset 8 in the boot file
# Table structure (56 bytes starting at offset 8):
#   Offset 8-11:  LBA of Primary Volume Descriptor (PVD)
#   Offset 12-15: LBA of boot file itself
#   Offset 16-19: Length of boot file in bytes
#   Offset 20-23: Checksum (sum of all uint32 dwords from offset 64 to end)
#   Offset 24-63: Reserved zeros (40 bytes)
#
# IMPORTANT: This patching is needed for both BootFile and BootImage modes when
# the boot file is isolinux.bin or ldlinux.sys. Without patching, ISOLINUX will
# report "Image checksum error" because the LBA in the table won't match the
# actual location in the ISO.
if ($EnableBoot) {
    # Default list of boot files that need info table patching
    $bootInfoTableFiles = @("isolinux.bin", "ldlinux.sys")
    
    # Determine the boot file name and path based on mode
    if ($SourceIsoMetadata -and $SourceIsoMetadata.HasBoot) {
        # SourceIso mode - need to patch boot info table if it's ISOLINUX
        # For no-emulation boot, the boot image is a file (isolinux.bin) that needs patching
        if ($SourceIsoMetadata.BootMediaType -eq 0) {
            # No-emulation boot - find the boot file in the new ISO
            # The boot file name should be isolinux.bin or similar
            $bootFileName = "isolinux.bin"  # Default for no-emulation boot
            # Find the file in the file locations
            $bootFileLBAForPatch = 0
            foreach ($dir in $directories) {
                foreach ($file in $dir.Files) {
                    if ($file.Name -ieq "isolinux.bin" -or $file.Name -ieq "ISOLINUX.BIN") {
                        $bootFileLBAForPatch = $fileLocations[$file.FullPath]
                        Write-Host "Found isolinux.bin at sector $bootFileLBAForPatch for boot info table patching"
                        break
                    }
                }
                if ($bootFileLBAForPatch -gt 0) { break }
            }
            if ($bootFileLBAForPatch -gt 0) {
                $bootFilePathForPatch = "SourceIso"  # Marker that we need to use BootImageData
            } else {
                Write-Warning "Could not find isolinux.bin in ISO for boot info table patching"
                $bootFileName = ""
                $bootFilePathForPatch = ""
                $bootFileLBAForPatch = 0
            }
        } else {
            # Floppy/HDD emulation boot - boot image is raw data, no patching needed
            $bootFileName = ""
            $bootFilePathForPatch = ""
            $bootFileLBAForPatch = 0
        }
    } elseif ($BootFileMode -and $BootFile) {
        $bootFileName = Split-Path $BootFile -Leaf
        $bootFilePathForPatch = $BootFilePath
        $bootFileLBAForPatch = $BootFileLBA
    } elseif ($BootImage) {
        # BootImage mode - check if the boot image is an isolinux.bin file
        $bootFileName = Split-Path $BootImage -Leaf
        $bootFilePathForPatch = $BootImage
        $bootFileLBAForPatch = $bootImageSector  # This is the LBA where boot image was written
    } else {
        # Embedded boot image - not a file, skip patching
        $bootFileName = ""
        $bootFilePathForPatch = ""
        $bootFileLBAForPatch = 0
    }
    
    # Check if the boot file needs patching
    if ($bootInfoTableFiles -contains $bootFileName) {
        Write-Host "Patching boot info table in $bootFileName..."
        
        $binStart = $bootFileLBAForPatch * $SectorSize
        
        # Get the boot file bytes - either from SourceIso or from filesystem
        if ($bootFilePathForPatch -eq "SourceIso" -and $BootImageData) {
            # SourceIso mode - use the extracted boot image data
            $originalBytes = $BootImageData
            $binLen = $originalBytes.Length
            Write-Host "  Using boot image data from SourceIso ($binLen bytes)"
        } elseif ($bootFilePathForPatch -and (Test-Path $bootFilePathForPatch)) {
            # BootFile or BootImage mode - read from filesystem
            $originalBytes = [System.IO.File]::ReadAllBytes($bootFilePathForPatch)
            $binLen = $originalBytes.Length
        } else {
            Write-Warning "Cannot patch boot info table: boot file not found"
            $originalBytes = $null
            $binLen = 0
        }
        
        if ($originalBytes -and $binLen -gt 64) {
            # Calculate checksum from boot file bytes
            # ISOLINUX checksum is the SUM of all DWORDs from offset 64 to end of file
            # (NOT including the first 64 bytes which contain the boot info table)
            # IMPORTANT: The source file may already have a table from a previous ISO extraction
            # but we only sum from offset 64, so the table doesn't affect the checksum
            $checksum = [uint32]0
            for ($i = 64; $i -lt ($originalBytes.Length - 3); $i += 4) {
                $checksum = ($checksum + [BitConverter]::ToUInt32($originalBytes, $i)) -band [uint32]::MaxValue
            }
            
            # Write the boot info table at the boot file's location in the ISO
            $isoFileStream.Position = $binStart + 8
            $bw.Write([BitConverter]::GetBytes([uint32]$pvdSector))           # offset 8:  LBA of PVD
            $bw.Write([BitConverter]::GetBytes([uint32]$bootFileLBAForPatch)) # offset 12: LBA of boot file
            $bw.Write([BitConverter]::GetBytes([uint32]$binLen))              # offset 16: boot file length
            $bw.Write([BitConverter]::GetBytes([uint32]$checksum))            # offset 20: checksum
            $bw.Write((New-Object byte[] 40))                                 # offset 24-63: reserved zeros
            
            Write-Host "  PVD LBA:        $pvdSector"
            Write-Host "  Boot file LBA:  $bootFileLBAForPatch"
            Write-Host "  Boot file size: $binLen bytes"
            Write-Host "  Checksum:       0x$($checksum.ToString('X8'))"
        }
    }
}

# Save output
$bw.Flush()

# FIX: Guarantee physical file length exactly matches the sector structure requested by QEMU's block driver
$expectedLength = [long]$volumeSpaceSize * [long]$SectorSize
if ($isoFileStream.Length -lt $expectedLength) {
    $isoFileStream.SetLength($expectedLength)
}

$bw.Close()
$isoFileStream.Close()

# Move temp file to destination
if (Test-Path $DestinationPath) {
    Remove-Item $DestinationPath -Force
}
Move-Item $tempIsoPath $DestinationPath -Force

Write-Host "Created ISO: $DestinationPath"
Write-Host "  - Directories: $($directories.Count)"
Write-Host "  - Files: $totalFiles"
Write-Host "  - Size: $($volumeSpaceSize * $SectorSize) bytes"
if ($EnableBoot) { Write-Host "  - Bootable: Yes (El Torito)" }
if (-not $NoJoliet) { Write-Host "  - Joliet: Yes (UCS-2, preserves case)" }
if ($EnableRockRidge) { Write-Host "  - Rock Ridge: Yes (POSIX attributes, long filenames)" }

# Clean up temporary merged folder if created
if ($MergedFolder -and (Test-Path $MergedFolder)) {
    Remove-Item -Path $MergedFolder -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "Cleaned up temporary merged folder"
}

# Clean up extracted embedded ISO if created
if ($ExtractedIsoPath -and (Test-Path $ExtractedIsoPath)) {
    Remove-Item -Path $ExtractedIsoPath -Force -ErrorAction SilentlyContinue
    Write-Host "Cleaned up temporary extracted ISO file"
}

# Clean up source ISO stream if opened
if ($SourceIsoStream) {
    $SourceIsoStream.Close()
    $SourceIsoStream = $null
}

# If running without parameters (embedded or companion ISO mode, or no system source), wait for user input before exiting
# Only do this if running interactively (not in a test environment) and -NoWait was not specified
if (-not $NoWait -and $Host.UI -and $Host.UI.RawUI) {
    # Wait if: embedded ISO, companion ISO, or no system source (ran without parameters)
    if ($useEmbeddedIso -or $useCompanionIso -or (-not $SystemFolder -and -not $SourceIso)) {
        Write-Host ""
        Write-Host "Press any key to exit..." -ForegroundColor Cyan
        try {
            $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
        } catch {
            # Ignore errors if running non-interactively
        }
    }
}
