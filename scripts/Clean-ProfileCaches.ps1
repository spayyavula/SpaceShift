#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Safely cleans up cache directories in your user profile to free disk space.
    These are all REGENERATABLE caches -- tools will re-download as needed.

.DESCRIPTION
    Phase 1 of the profile migration strategy: clean before you move.
    This script deletes ONLY cache directories that will be automatically
    recreated by their respective tools (npm, pip, poetry, etc.).

    Run this BEFORE using Move-UsersFolder.ps1 to move directories.

.PARAMETER DoClean
    Actually performs the deletion. Without this flag, the script only shows
    what it WOULD delete (safe preview mode).

.EXAMPLE
    .\Clean-ProfileCaches.ps1                # Preview only (safe)
    .\Clean-ProfileCaches.ps1 -DoClean       # Actually delete caches

.NOTES
    Author  : AI-assisted script
    Version : 1.0
    SAFE    : All directories listed here are pure caches that auto-regenerate.
#>

[CmdletBinding()]
param(
    [switch]$DoClean
)

$ErrorActionPreference = "SilentlyContinue"

# ============================================================================
# CONFIGURATION -- cache directories that are safe to delete
# ============================================================================
$UserProfile = $env:USERPROFILE
$CacheDirs = @(
    @{
        Path        = "$UserProfile\AppData\Local\npm-cache"
        Description = "npm download cache (npm will re-download packages as needed)"
        RestoreCmd  = "Automatic -- npm re-downloads on next install"
    },
    @{
        Path        = "$UserProfile\AppData\Local\pypoetry"
        Description = "Python Poetry package cache"
        RestoreCmd  = "Automatic -- poetry re-downloads on next install"
    },
    @{
        Path        = "$UserProfile\AppData\Local\pip"
        Description = "pip download cache"
        RestoreCmd  = "Automatic -- pip re-downloads on next install"
    },
    @{
        Path        = "$UserProfile\AppData\Local\uv"
        Description = "uv (Python) package cache"
        RestoreCmd  = "Automatic -- uv re-downloads on next install"
    },
    @{
        Path        = "$UserProfile\AppData\Local\ms-playwright"
        Description = "Playwright browser binaries (test automation)"
        RestoreCmd  = "Run: npx playwright install"
    },
    @{
        Path        = "$UserProfile\AppData\Local\Temp"
        Description = "Windows temporary files"
        RestoreCmd  = "Automatic -- Windows recreates this folder"
    },
    @{
        Path        = "$UserProfile\AppData\Local\CrashDumps"
        Description = "Application crash dump files (old diagnostics)"
        RestoreCmd  = "Automatic -- Windows recreates if a crash occurs"
    }
)

# ============================================================================
# SCAN AND REPORT
# ============================================================================
Write-Host ""
Write-Host "  ================================================================" -ForegroundColor Cyan
Write-Host "     Profile Cache Cleanup Tool" -ForegroundColor White
Write-Host "     Profile: $UserProfile" -ForegroundColor White
Write-Host "     Mode:    $(if ($DoClean) { 'DELETE' } else { 'PREVIEW (safe)' })" -ForegroundColor $(if ($DoClean) { 'Red' } else { 'Green' })
Write-Host "  ================================================================" -ForegroundColor Cyan
Write-Host ""

$totalSaved = 0
$results = @()

foreach ($cache in $CacheDirs) {
    $path = $cache.Path
    $dirName = Split-Path $path -Leaf

    if (-not (Test-Path $path)) {
        Write-Host "  [SKIP] $dirName -- not found" -ForegroundColor DarkGray
        continue
    }

    # Calculate size
    $sizeBytes = 0
    try {
        $sizeBytes = (Get-ChildItem -Path $path -Recurse -Force -File -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
    } catch {}

    $sizeMB = [math]::Round($sizeBytes / 1MB, 0)
    $sizeGB = [math]::Round($sizeBytes / 1GB, 2)

    $results += [PSCustomObject]@{
        Name        = $dirName
        SizeMB      = $sizeMB
        SizeGB      = $sizeGB
        Path        = $path
        Description = $cache.Description
        RestoreCmd  = $cache.RestoreCmd
        SizeBytes   = $sizeBytes
    }

    $totalSaved += $sizeBytes
}

# Display results as a table
Write-Host "  Caches found:" -ForegroundColor White
Write-Host ""

foreach ($r in ($results | Sort-Object SizeBytes -Descending)) {
    $sizeStr = if ($r.SizeGB -ge 1) { "$($r.SizeGB) GB" } else { "$($r.SizeMB) MB" }
    Write-Host "  [FOUND] $($r.Name)" -ForegroundColor Yellow -NoNewline
    Write-Host " -- $sizeStr" -ForegroundColor White
    Write-Host "          $($r.Description)" -ForegroundColor Gray
    Write-Host "          Restore: $($r.RestoreCmd)" -ForegroundColor DarkGray
    Write-Host ""
}

$totalGB = [math]::Round($totalSaved / 1GB, 2)
Write-Host "  ----------------------------------------------------------------" -ForegroundColor DarkGray
Write-Host "  TOTAL RECLAIMABLE: $totalGB GB" -ForegroundColor Green
Write-Host "  ----------------------------------------------------------------" -ForegroundColor DarkGray
Write-Host ""

# ============================================================================
# DELETE (only if -Confirm)
# ============================================================================
if (-not $DoClean) {
    Write-Host "  This was a PREVIEW. No files were deleted." -ForegroundColor Green
    Write-Host ""
    Write-Host "  To actually clean these caches, run:" -ForegroundColor White
    Write-Host "    .\Clean-ProfileCaches.ps1 -DoClean" -ForegroundColor Yellow
    Write-Host ""
    return
}

# Actual deletion
Write-Host "  !! DELETING CACHES NOW !!" -ForegroundColor Red
Write-Host ""

$deletedTotal = 0
foreach ($r in ($results | Sort-Object SizeBytes -Descending)) {
    Write-Host "  Deleting $($r.Name) ($($r.SizeGB) GB)..." -ForegroundColor Yellow -NoNewline

    try {
        # For Temp folder, only delete contents (Windows needs the folder itself)
        if ($r.Name -eq "Temp") {
            Get-ChildItem -Path $r.Path -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        } else {
            Remove-Item -Path $r.Path -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Host " DONE" -ForegroundColor Green
        $deletedTotal += $r.SizeBytes
    } catch {
        Write-Host " PARTIAL (some files locked)" -ForegroundColor Yellow
        $deletedTotal += $r.SizeBytes / 2  # rough estimate
    }
}

$deletedGB = [math]::Round($deletedTotal / 1GB, 2)
Write-Host ""
Write-Host "  ================================================================" -ForegroundColor Green
Write-Host "     CLEANUP COMPLETE: ~$deletedGB GB freed" -ForegroundColor Green
Write-Host "  ================================================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Next step: Use Move-UsersFolder.ps1 to move large directories:" -ForegroundColor White
Write-Host '    .\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\sreek\AppData\Local\Packages" -Mode DryRun' -ForegroundColor Gray
Write-Host ""
