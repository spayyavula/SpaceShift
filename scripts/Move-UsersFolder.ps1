#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Safely moves C:\Users (or a single subdirectory) to another drive (D: or E:)
    with full logging, verification, and rollback.

.DESCRIPTION
    This script migrates the C:\Users folder -- or a single directory you specify --
    to D: or E: drive using a multi-phase approach:
    Pre-flight checks -> Copy -> Verify -> Switch (junction) -> Rollback if needed.

    CAUTIOUS MODE: Use -SourceDirectory to migrate a single folder first (e.g.,
    C:\Users\sreek) before committing to the full C:\Users migration.
    Single-directory mode does NOT require Safe Mode for the Switch phase.

    AUTOMATIC DRIVE SELECTION: The script checks D: first. If D: doesn't exist or
    doesn't have enough free space, it automatically falls back to E:. You can also
    force a specific drive with the -TargetDrive parameter.

    It uses Robocopy for reliable copying and creates a symbolic junction so that
    the source path transparently points to the new location after migration.

    IMPORTANT: When migrating the entire C:\Users folder, this script should ideally
    be run from a secondary admin account or in Safe Mode to minimize locked files.
    The "Switch" phase for full C:\Users REQUIRES a reboot into Safe Mode.

.PARAMETER Mode
    DryRun    - Simulates everything without making changes (DEFAULT - safe to run anytime)
    Copy      - Copies files to target drive (does NOT switch yet)
    Verify    - Compares source and destination to ensure copy integrity
    Switch    - Renames original and creates junction (Safe Mode required for full C:\Users only)
    Rollback  - Undoes the switch: removes junction, restores original folder
    Status    - Shows current state of migration

.PARAMETER SourceDirectory
    Optional: full path to a SINGLE directory to migrate instead of all of C:\Users.
    Examples: "C:\Users\sreek", "C:\Users\sreek\AppData"
    When specified, the script migrates only that directory (no Safe Mode needed).
    When omitted, the script migrates the entire C:\Users folder (original behavior).

.PARAMETER TargetDrive
    Force a specific drive letter: D or E. If omitted, the script auto-selects
    the first drive (D then E) that exists and has enough free space.

.PARAMETER AutoResume
    Internal flag used by the scheduled task after Safe Mode reboot.
    DO NOT use this manually -- the script sets it up automatically.

.PARAMETER SkipSafeModeReboot
    Skip the automatic Safe Mode reboot during Switch phase.
    Use this ONLY if you are already in Safe Mode or want to force the switch
    in normal mode (not recommended -- locked files may cause failures).

.EXAMPLE
    # --- Single directory mode (CAUTIOUS - recommended to try first) ---
    .\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\sreek"                        # DryRun single dir
    .\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\sreek" -Mode Copy             # Copy single dir
    .\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\sreek" -Mode Verify           # Verify single dir
    .\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\sreek" -Mode Switch           # Switch single dir (no Safe Mode needed)
    .\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\sreek" -Mode Rollback         # Rollback single dir

    # --- Full C:\Users mode (original behavior) ---
    .\Move-UsersFolder.ps1                          # DryRun with auto drive selection
    .\Move-UsersFolder.ps1 -Mode DryRun             # Same as above
    .\Move-UsersFolder.ps1 -Mode Copy               # Copy to best available drive
    .\Move-UsersFolder.ps1 -Mode Copy -TargetDrive E  # Force E: drive
    .\Move-UsersFolder.ps1 -Mode Verify
    .\Move-UsersFolder.ps1 -Mode Switch             # Auto-reboots into Safe Mode first!
    .\Move-UsersFolder.ps1 -Mode Switch -SkipSafeModeReboot  # Skip Safe Mode (risky)
    .\Move-UsersFolder.ps1 -Mode Rollback           # If something goes wrong
    .\Move-UsersFolder.ps1 -Mode Status

.NOTES
    Author  : AI-assisted script
    Version : 4.0
    WARNING : Moving C:\Users is an advanced operation. Back up your data first!
              Use -SourceDirectory to test with a single folder first!
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [ValidateSet("DryRun", "Copy", "Verify", "Switch", "Rollback", "Status")]
    [string]$Mode = "DryRun",

    [Parameter(Mandatory = $false)]
    [string]$SourceDirectory = "",

    [Parameter(Mandatory = $false)]
    [ValidateSet("D", "E")]
    [string]$TargetDrive = "",

    [Parameter(Mandatory = $false)]
    [switch]$AutoResume,

    [Parameter(Mandatory = $false)]
    [switch]$SkipSafeModeReboot,

    [Parameter(Mandatory = $false)]
    [switch]$AutoConfirm
)

# ============================================================================
# CONFIGURATION
# ============================================================================

# --- Single-directory mode detection ---
$Script:SingleDirMode = $false
if ($SourceDirectory -ne "") {
    # Validate the source directory exists
    if (-not (Test-Path $SourceDirectory -PathType Container)) {
        Write-Host "[ERROR] SourceDirectory '$SourceDirectory' does not exist or is not a directory!" -ForegroundColor Red
        exit 1
    }
    # Normalize path (remove trailing backslash)
    $SourceDirectory = $SourceDirectory.TrimEnd('\')
    $Script:SingleDirMode   = $true
    $Script:SourcePath      = $SourceDirectory
    $dirName                = Split-Path $SourceDirectory -Leaf
    $Script:BackupName      = "$SourceDirectory.old"      # e.g., C:\Users\sreek.old
    # Compute relative path from C:\ for destination mirroring
    # e.g., C:\Users\sreek -> Users\sreek, so dest becomes D:\Users\sreek
    $Script:SourceRelPath   = $SourceDirectory.Substring(3)  # strip "C:\"
    Write-Host "[INFO] SINGLE DIRECTORY MODE: Migrating '$SourceDirectory' only" -ForegroundColor Green
    Write-Host "[INFO] This is the cautious approach -- no Safe Mode required for Switch." -ForegroundColor Green
    Write-Host ""
} else {
    $Script:SourcePath      = "C:\Users"
    $Script:BackupName      = "C:\Users.old"          # renamed original during Switch
    $Script:SourceRelPath   = "Users"
}

$Script:LogDir          = "C:\ps_script\logs"
$Script:LogFile         = Join-Path $LogDir "migration_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
$Script:RobocopyLog     = Join-Path $LogDir "robocopy_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
$Script:StateFile       = "C:\ps_script\migration_state.json"
$Script:MinFreeSpaceGB  = 10   # extra headroom beyond source folder size
$Script:CandidateDrives = @("D", "E")  # drives to check, in priority order
$Script:SafeModeTaskName = "MoveUsersFolder_SafeModeResume"
$Script:ScriptFullPath   = $MyInvocation.MyCommand.Path  # absolute path to this script

# ============================================================================
# SAFE MODE DETECTION & MANAGEMENT
# ============================================================================
function Test-InSafeMode {
    <#
    .SYNOPSIS
        Returns $true if Windows is currently booted in Safe Mode.
        Uses multiple detection methods for reliability.
    #>
    # Method 1: WMI BootupState
    try {
        $bootState = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).BootupState
        # "Normal boot" = not safe mode; anything else (e.g., "Fail-safe boot") = safe mode
        if ($bootState -ne "Normal boot") {
            return $true
        }
    } catch {
        # WMI might not be available in minimal Safe Mode, fall through to method 2
    }

    # Method 2: Registry key exists only in Safe Mode
    try {
        $safeBootOption = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\Option" -ErrorAction Stop
        if ($null -ne $safeBootOption) {
            return $true
        }
    } catch {
        # Key doesn't exist = not in Safe Mode
    }

    # Method 3: Check environment variable (set by some Safe Mode configurations)
    $safeMode = [System.Environment]::GetEnvironmentVariable("SAFEBOOT_OPTION")
    if ($safeMode) {
        return $true
    }

    return $false
}

function Get-SafeModeType {
    <# Returns "Minimal", "Network", "DSRepair", or "Unknown" if in Safe Mode, $null if not #>
    try {
        $option = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\Option" -ErrorAction Stop).OptionValue
        switch ($option) {
            0 { return "Minimal" }
            1 { return "Network" }
            2 { return "DSRepair" }
            default { return "Unknown ($option)" }
        }
    } catch {
        return $null
    }
}

function Test-BitLockerEnabled {
    <#
    .SYNOPSIS
        Checks if BitLocker is enabled on C: drive.
        Safe Mode may trigger BitLocker recovery key prompt!
    #>
    try {
        $blStatus = Get-BitLockerVolume -MountPoint "C:" -ErrorAction Stop
        if ($blStatus.ProtectionStatus -eq "On") {
            return $true
        }
    } catch {
        # BitLocker cmdlets might not be available (Home edition, etc.)
        # Try alternative: manage-bde
        try {
            $bdeOutput = manage-bde -status C: 2>$null
            if ($bdeOutput -match "Protection Status:\s+Protection On") {
                return $true
            }
        } catch {
            # Can't determine -- assume not enabled
        }
    }
    return $false
}

function Test-PendingSafeModeBoot {
    <#
    .SYNOPSIS
        Checks if bcdedit is already configured to boot into Safe Mode.
        This catches cases where a previous attempt set the flag but reboot didn't happen.
    #>
    try {
        $bcdOutput = bcdedit /enum "{current}" 2>$null
        if ($bcdOutput -match "safeboot\s+(Minimal|Network)") {
            return $true
        }
    } catch {}
    return $false
}

function Register-SafeModeResumeTask {
    <#
    .SYNOPSIS
        Creates a scheduled task that auto-runs this script in Switch mode after
        the Safe Mode reboot. Runs as SYSTEM so it doesn't depend on which user logs in.
    #>
    Write-Log "Creating scheduled task for auto-resume after reboot..." -Level INFO

    # Build the command the task will run
    $scriptPath = $Script:ScriptFullPath
    $taskArgs   = "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" -Mode Switch -AutoResume"
    if ($Script:SelectedDrive) {
        $taskArgs += " -TargetDrive $($Script:SelectedDrive)"
    }

    Write-Log "  Task command: powershell.exe $taskArgs" -Level DEBUG

    try {
        # Remove any existing task with the same name first
        Unregister-ScheduledTask -TaskName $Script:SafeModeTaskName -Confirm:$false -ErrorAction SilentlyContinue

        $action  = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $taskArgs
        # Trigger: at system startup (runs before any user logs in)
        $trigger = New-ScheduledTaskTrigger -AtStartup
        # Run as SYSTEM with highest privileges
        $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
        # Settings: allow task to run in Safe Mode, don't stop if on battery
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -StartWhenAvailable -DontStopOnIdleEnd

        Register-ScheduledTask -TaskName $Script:SafeModeTaskName -Action $action -Trigger $trigger `
            -Principal $principal -Settings $settings -Description "Auto-resume Users folder migration after Safe Mode reboot" `
            -Force -ErrorAction Stop | Out-Null

        Write-Log "  Scheduled task '$($Script:SafeModeTaskName)' created successfully" -Level SUCCESS
        return $true
    } catch {
        Write-Log "  FAILED to create scheduled task: $_" -Level ERROR
        Write-Log "  You will need to manually run the script after rebooting into Safe Mode:" -Level WARN
        Write-Log "    powershell -ExecutionPolicy Bypass -File `"$scriptPath`" -Mode Switch -SkipSafeModeReboot" -Level WARN
        return $false
    }
}

function Remove-SafeModeResumeTask {
    <# Cleans up the scheduled task after successful switch or rollback #>
    try {
        $existing = Get-ScheduledTask -TaskName $Script:SafeModeTaskName -ErrorAction SilentlyContinue
        if ($existing) {
            Unregister-ScheduledTask -TaskName $Script:SafeModeTaskName -Confirm:$false -ErrorAction Stop
            Write-Log "Cleaned up scheduled task '$($Script:SafeModeTaskName)'" -Level SUCCESS
        }
    } catch {
        Write-Log "WARNING: Could not remove scheduled task '$($Script:SafeModeTaskName)': $_" -Level WARN
        Write-Log "You may want to remove it manually via Task Scheduler." -Level WARN
    }
}

function Set-SafeModeBoot {
    <# Configures bcdedit to boot into Safe Mode (Minimal) on next restart #>
    Write-Log "Setting bcdedit to boot into Safe Mode (Minimal)..." -Level INFO
    try {
        $result = bcdedit /set "{current}" safeboot minimal 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "bcdedit FAILED: $result" -Level ERROR
            return $false
        }
        Write-Log "  bcdedit configured: next boot will be Safe Mode (Minimal)" -Level SUCCESS
        return $true
    } catch {
        Write-Log "EXCEPTION setting bcdedit: $_" -Level ERROR
        return $false
    }
}

function Remove-SafeModeBoot {
    <#
    .SYNOPSIS
        Removes the safeboot flag from bcdedit so the NEXT reboot returns to normal mode.
        CRITICAL: Must be called after the Switch phase completes, otherwise
        the system will keep booting into Safe Mode indefinitely!
    #>
    Write-Log "Removing Safe Mode boot flag (bcdedit)..." -Level INFO
    try {
        $result = bcdedit /deletevalue "{current}" safeboot 2>&1
        if ($LASTEXITCODE -ne 0) {
            # Check if it's just "not found" (already removed)
            if ($result -match "not found|does not exist|Element not found") {
                Write-Log "  Safe Mode boot flag was already cleared" -Level DEBUG
                return $true
            }
            Write-Log "  bcdedit deletevalue FAILED: $result" -Level ERROR
            Write-Log "  WARNING: System may still boot into Safe Mode!" -Level ERROR
            Write-Log "  Manual fix: run 'bcdedit /deletevalue {current} safeboot' from elevated cmd" -Level ERROR
            return $false
        }
        Write-Log "  Safe Mode boot flag removed -- next reboot will be NORMAL mode" -Level SUCCESS
        return $true
    } catch {
        Write-Log "EXCEPTION removing safeboot: $_" -Level ERROR
        Write-Log "  Manual fix: run 'bcdedit /deletevalue {current} safeboot' from elevated cmd" -Level ERROR
        return $false
    }
}

function Start-SafeModePrep {
    <#
    .SYNOPSIS
        Full Safe Mode preparation workflow:
        1. Check BitLocker (warn about recovery key)
        2. Check if already pending Safe Mode boot
        3. Save migration state
        4. Create scheduled task for auto-resume
        5. Set bcdedit safeboot flag
        6. Offer to reboot now
        Returns $true if reboot is happening, $false if user cancelled or error.
    #>
    Write-Banner "SAFE MODE PREPARATION"

    # --- Step 1: BitLocker check ---
    Write-Log "Checking BitLocker status on C: drive..." -Level INFO
    $bitlockerOn = Test-BitLockerEnabled
    if ($bitlockerOn) {
        Write-Host ""
        Write-Host "  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!" -ForegroundColor Red
        Write-Host "     BITLOCKER IS ENABLED ON C: DRIVE!" -ForegroundColor Red
        Write-Host "  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!" -ForegroundColor Red
        Write-Host ""
        Write-Log "BitLocker is ENABLED on C: drive!" -Level ERROR
        Write-Log "Rebooting into Safe Mode will likely prompt for your BitLocker RECOVERY KEY." -Level ERROR
        Write-Log "If you don't have your recovery key, you will be LOCKED OUT of your system!" -Level ERROR
        Write-Log "" -Level INFO
        Write-Log "Where to find your BitLocker recovery key:" -Level INFO
        Write-Log "  1. Microsoft account: https://account.microsoft.com/devices/recoverykey" -Level INFO
        Write-Log "  2. Printed copy or USB drive (if you saved it during setup)" -Level INFO
        Write-Log "  3. Your organization's IT department (if work device)" -Level INFO
        Write-Log "" -Level INFO

        $blConfirm = Read-Host "  Do you have your BitLocker recovery key ready? (yes/no)"
        if ($blConfirm -notmatch "^y(es)?$") {
            Write-Log "ABORTING: User does not have BitLocker recovery key." -Level WARN
            Write-Log "Find your recovery key first, then run -Mode Switch again." -Level INFO
            return $false
        }
        Write-Log "User confirmed BitLocker recovery key is available" -Level INFO
    } else {
        Write-Log "BitLocker is not enabled on C: (or could not be detected) -- OK" -Level SUCCESS
    }

    # --- Step 2: Check if bcdedit already has safeboot pending ---
    if (Test-PendingSafeModeBoot) {
        Write-Log "bcdedit already has a safeboot flag set from a previous attempt!" -Level WARN
        Write-Log "This means a Safe Mode reboot was configured but may not have completed." -Level WARN
        $pendingChoice = Read-Host "  Continue with existing Safe Mode config? (yes = reboot now, no = cancel and clean up)"
        if ($pendingChoice -notmatch "^y(es)?$") {
            Write-Log "Cleaning up stale Safe Mode configuration..." -Level INFO
            Remove-SafeModeBoot
            Remove-SafeModeResumeTask
            Write-Log "Cleaned up. Run -Mode Switch again when ready." -Level INFO
            return $false
        }
        # Fall through to reboot
        Write-Log "Proceeding with existing Safe Mode configuration" -Level INFO

        # Still ensure the scheduled task exists
        Register-SafeModeResumeTask | Out-Null

        Save-State @{
            Phase            = "PendingSafeModeSwitch"
            Timestamp        = (Get-Date -Format "o")
            TargetDrive      = $Script:SelectedDrive
            DestPath         = $Script:DestPath
            BitLockerWarned  = $bitlockerOn
            SafeModeTaskName = $Script:SafeModeTaskName
        }

        # Skip to reboot prompt
        Write-Log "" -Level INFO
        Write-Log "Ready to reboot into Safe Mode." -Level INFO
    } else {
        # --- Step 3: Save state ---
        Save-State @{
            Phase            = "PendingSafeModeSwitch"
            Timestamp        = (Get-Date -Format "o")
            TargetDrive      = $Script:SelectedDrive
            DestPath         = $Script:DestPath
            BitLockerWarned  = $bitlockerOn
            SafeModeTaskName = $Script:SafeModeTaskName
        }

        # --- Step 4: Create scheduled task ---
        $taskCreated = Register-SafeModeResumeTask
        if (-not $taskCreated) {
            Write-Log "Scheduled task creation failed. You can still reboot manually." -Level WARN
        }

        # --- Step 5: Set bcdedit safeboot ---
        $bcdSet = Set-SafeModeBoot
        if (-not $bcdSet) {
            Write-Log "FAILED to configure Safe Mode boot!" -Level ERROR
            Write-Log "Cleaning up scheduled task..." -Level WARN
            Remove-SafeModeResumeTask
            Write-Log "You can try rebooting into Safe Mode manually (hold Shift while clicking Restart)." -Level INFO
            Write-Log "Then run: .\Move-UsersFolder.ps1 -Mode Switch -SkipSafeModeReboot" -Level INFO
            return $false
        }
    }

    # --- Step 6: Reboot prompt ---
    Write-Separator
    Write-Host ""
    Write-Host "  =============================================" -ForegroundColor Yellow
    Write-Host "     READY TO REBOOT INTO SAFE MODE" -ForegroundColor Yellow
    Write-Host "  =============================================" -ForegroundColor Yellow
    Write-Host ""
    Write-Log "What happens next:" -Level INFO
    Write-Log "  1. Your PC will restart into Safe Mode (Minimal)" -Level INFO
    Write-Log "  2. The switch operation will run AUTOMATICALLY at startup" -Level INFO
    Write-Log "  3. After the switch, your PC will reboot back to NORMAL mode" -Level INFO
    if ($bitlockerOn) {
        Write-Log "  ** You will need to enter your BitLocker recovery key at boot! **" -Level WARN
    }
    Write-Log "" -Level INFO
    Write-Log "  If anything goes wrong after the switch:" -Level WARN
    Write-Log "    - Boot into Safe Mode manually (hold Shift + Restart)" -Level WARN
    Write-Log "    - Run: .\Move-UsersFolder.ps1 -Mode Rollback" -Level WARN
    Write-Host ""

    $rebootConfirm = Read-Host "  Type 'REBOOT' to restart now, or anything else to cancel"
    if ($rebootConfirm -ne "REBOOT") {
        Write-Log "Reboot CANCELLED by user." -Level WARN
        Write-Log "Safe Mode boot flag is still set! Options:" -Level WARN
        Write-Log "  1. Run -Mode Switch again and type REBOOT when ready" -Level INFO
        Write-Log "  2. To cancel completely, run: bcdedit /deletevalue {current} safeboot" -Level INFO
        return $false
    }

    Write-Log "REBOOTING INTO SAFE MODE NOW..." -Level PHASE
    Write-Log "See you on the other side!" -Level INFO

    # Give user a moment to read the output
    Start-Sleep -Seconds 3

    # Restart the computer
    Restart-Computer -Force
    return $true  # Won't actually reach here due to reboot
}

# ============================================================================
# AUTO DRIVE SELECTION
# ============================================================================
function Select-TargetDrive {
    <#
    .SYNOPSIS
        Picks the best target drive automatically, or validates a user-forced choice.
        Returns the drive letter (e.g. "D") or $null if nothing works.
    #>
    param([string]$ForcedDrive = "")

    # Quick helper: get free space in GB for a drive letter
    function Get-DriveFreeGB([string]$Letter) {
        $drv = Get-PSDrive -Name $Letter -ErrorAction SilentlyContinue
        if ($drv -and $drv.Free) {
            return [math]::Round($drv.Free / 1GB, 2)
        }
        return -1
    }

    # Estimate source folder size (cached so we only scan once)
    if (-not $Script:UsersSizeGB) {
        Write-Log "Calculating $($Script:SourcePath) folder size (this may take a minute)..." -Level INFO
        try {
            $totalBytes = (Get-ChildItem -Path $Script:SourcePath -Recurse -Force -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
            $Script:UsersSizeGB = [math]::Round($totalBytes / 1GB, 2)
        } catch {
            $defaultSize = if ($Script:SingleDirMode) { 20 } else { 50 }
            Write-Log "Could not calculate folder size: $_ (defaulting to $defaultSize GB estimate)" -Level WARN
            $Script:UsersSizeGB = $defaultSize
        }
        Write-Log "$($Script:SourcePath) size: $($Script:UsersSizeGB) GB" -Level INFO
    }

    $requiredGB = $Script:UsersSizeGB + $Script:MinFreeSpaceGB

    # --- If user forced a specific drive, validate it ---
    if ($ForcedDrive -ne "") {
        Write-Log "User requested target drive: $($ForcedDrive):" -Level INFO
        if (-not (Test-Path "$($ForcedDrive):\")) {
            Write-Log "$($ForcedDrive): drive does NOT exist or is not accessible!" -Level ERROR
            return $null
        }
        $freeGB = Get-DriveFreeGB $ForcedDrive
        Write-Log "$($ForcedDrive): drive free space: $freeGB GB (need $requiredGB GB)" -Level INFO
        if ($freeGB -ge $requiredGB) {
            Write-Log "$($ForcedDrive): drive has sufficient space" -Level SUCCESS
            return $ForcedDrive
        } else {
            Write-Log "$($ForcedDrive): drive has INSUFFICIENT space ($freeGB GB free, need $requiredGB GB)!" -Level ERROR
            return $null
        }
    }

    # --- Auto-selection: try each candidate in order ---
    Write-Log "Auto-selecting target drive (need $requiredGB GB: $($Script:UsersSizeGB) GB data + $($Script:MinFreeSpaceGB) GB headroom)..." -Level INFO
    Write-Separator

    foreach ($letter in $Script:CandidateDrives) {
        Write-Log "Checking $($letter): drive..." -Level INFO

        # Does it exist?
        if (-not (Test-Path "$($letter):\")) {
            Write-Log "  $($letter): drive does NOT exist or is not accessible - skipping" -Level WARN
            continue
        }
        Write-Log "  $($letter): drive is accessible" -Level DEBUG

        # Does it have space?
        $freeGB = Get-DriveFreeGB $letter
        if ($freeGB -lt 0) {
            Write-Log "  $($letter): could not read free space - skipping" -Level WARN
            continue
        }
        Write-Log "  $($letter): free space: $freeGB GB" -Level INFO

        if ($freeGB -ge $requiredGB) {
            Write-Log "  $($letter): has ENOUGH space ($freeGB GB >= $requiredGB GB)" -Level SUCCESS
            return $letter
        } else {
            Write-Log "  $($letter): INSUFFICIENT space ($freeGB GB < $requiredGB GB) - skipping" -Level WARN
        }
    }

    # Nothing worked
    Write-Log "NO suitable drive found! Checked: $($Script:CandidateDrives -join ', ')" -Level ERROR
    Write-Log "None of the candidate drives exist or have $requiredGB GB free." -Level ERROR
    Write-Log "Options:" -Level INFO
    Write-Log "  1. Free up space on D: or E:" -Level INFO
    Write-Log "  2. Connect an external drive as D: or E:" -Level INFO
    Write-Log "  3. Use -TargetDrive to force a specific drive (if you know space is OK)" -Level INFO
    return $null
}

# --- Resolve the target drive and set paths ---
# For Status/Rollback, try to read from saved state first so we don't need to re-scan
$Script:SelectedDrive = $null
$Script:DestPath      = $null

if ($Mode -in @("Status", "Rollback", "Verify", "Switch")) {
    # If -TargetDrive was explicitly provided, compute DestPath directly (don't rely on state)
    if ($TargetDrive -ne "") {
        $Script:SelectedDrive = $TargetDrive
        $Script:DestPath      = "$($TargetDrive):\$($Script:SourceRelPath)"
        Write-Host "[INFO] Using explicit target drive: $($TargetDrive):\ -> $($Script:DestPath)" -ForegroundColor Cyan
    }
    # Otherwise try to load drive from saved state
    elseif (Test-Path $Script:StateFile) {
        $savedState = Get-Content -Path $Script:StateFile -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($savedState.TargetDrive) {
            $Script:SelectedDrive = $savedState.TargetDrive
            # Always compute DestPath from current SourceRelPath (state may be from a different directory)
            $Script:DestPath = "$($savedState.TargetDrive):\$($Script:SourceRelPath)"
            Write-Host "[INFO] Loaded target drive from saved state: $($savedState.TargetDrive):" -ForegroundColor Cyan
        }
    }
    # If no saved state, try to detect from existing junction
    if (-not $Script:SelectedDrive) {
        $item = Get-Item -Path $Script:SourcePath -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            $target = $item.Target
            if ($target -match '^([A-Z]):\\') {
                $Script:SelectedDrive = $Matches[1]
                $Script:DestPath      = $target
                Write-Host "[INFO] Detected junction target drive: $($Script:SelectedDrive):" -ForegroundColor Cyan
            }
        }
        # Last resort: check which destination folder exists
        if (-not $Script:SelectedDrive) {
            foreach ($l in $Script:CandidateDrives) {
                $candidatePath = "$($l):\$($Script:SourceRelPath)"
                if (Test-Path $candidatePath) {
                    $Script:SelectedDrive = $l
                    $Script:DestPath      = $candidatePath
                    Write-Host "[INFO] Found existing copy at $candidatePath" -ForegroundColor Cyan
                    break
                }
            }
        }
        # Absolute fallback
        if (-not $Script:SelectedDrive) {
            $Script:SelectedDrive = "D"
            $Script:DestPath      = "D:\$($Script:SourceRelPath)"
        }
    }
}

# ============================================================================
# LOGGING HELPERS
# ============================================================================
function Write-Log {
    <# Writes a timestamped, color-coded message to console AND log file #>
    param(
        [string]$Message,
        [ValidateSet("INFO","WARN","ERROR","SUCCESS","DEBUG","PHASE")]
        [string]$Level = "INFO"
    )

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logLine   = "[$timestamp] [$Level] $Message"

    # Color mapping for console readability
    switch ($Level) {
        "INFO"    { $color = "Cyan"    }
        "WARN"    { $color = "Yellow"  }
        "ERROR"   { $color = "Red"     }
        "SUCCESS" { $color = "Green"   }
        "DEBUG"   { $color = "Gray"    }
        "PHASE"   { $color = "Magenta" }
    }

    Write-Host $logLine -ForegroundColor $color

    # Append to log file (create dir if needed)
    if (-not (Test-Path $Script:LogDir)) {
        New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null
    }
    Add-Content -Path $Script:LogFile -Value $logLine
}

function Write-Banner {
    param([string]$Title)
    $line = "=" * 70
    Write-Host ""
    Write-Host $line -ForegroundColor Magenta
    Write-Host "  $Title" -ForegroundColor White
    Write-Host $line -ForegroundColor Magenta
    Write-Host ""
    Write-Log $Title -Level PHASE
}

function Write-Separator {
    Write-Host ("-" * 70) -ForegroundColor DarkGray
}

# ============================================================================
# STATE MANAGEMENT (tracks migration progress for rollback)
# ============================================================================
function Save-State {
    param([hashtable]$State)
    $State | ConvertTo-Json -Depth 5 | Set-Content -Path $Script:StateFile -Force
    Write-Log "State saved to $($Script:StateFile)" -Level DEBUG
}

function Get-State {
    if (Test-Path $Script:StateFile) {
        $content = Get-Content -Path $Script:StateFile -Raw
        return ($content | ConvertFrom-Json)
    }
    return $null
}

# ============================================================================
# PRE-FLIGHT CHECKS
# ============================================================================
function Test-PreFlight {
    Write-Banner "PRE-FLIGHT CHECKS"

    $issues = @()

    # 1. Admin check
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    if ($isAdmin) {
        Write-Log "Running as Administrator" -Level SUCCESS
    } else {
        Write-Log "NOT running as Administrator - this script requires elevation!" -Level ERROR
        $issues += "Not running as Administrator"
    }

    # 2. Source exists
    if (Test-Path $Script:SourcePath) {
        Write-Log "Source path exists: $($Script:SourcePath)" -Level SUCCESS
    } else {
        Write-Log "Source path NOT found: $($Script:SourcePath)" -Level ERROR
        $issues += "Source path missing"
    }

    # 3. AUTO DRIVE SELECTION (replaces old hardcoded D: check)
    Write-Separator
    Write-Log "--- DRIVE SELECTION ---" -Level PHASE
    $chosenDrive = Select-TargetDrive -ForcedDrive $TargetDrive
    if ($chosenDrive) {
        $Script:SelectedDrive = $chosenDrive
        $Script:DestPath      = "$($chosenDrive):\$($Script:SourceRelPath)"
        Write-Log "SELECTED TARGET: $($Script:DestPath)" -Level SUCCESS

        # Show all drive space info for transparency
        Write-Separator
        Write-Log "Drive space summary:" -Level INFO
        foreach ($letter in $Script:CandidateDrives) {
            $drv = Get-PSDrive -Name $letter -ErrorAction SilentlyContinue
            if ($drv -and $drv.Free) {
                $freeGB = [math]::Round($drv.Free / 1GB, 2)
                $usedGB = [math]::Round($drv.Used / 1GB, 2)
                $totalGB = [math]::Round(($drv.Free + $drv.Used) / 1GB, 2)
                $marker = if ($letter -eq $chosenDrive) { " <-- SELECTED" } else { "" }
                Write-Log ("  {0}: {1,8} GB free / {2,8} GB total{3}" -f $letter, $freeGB, $totalGB, $marker) -Level INFO
            } else {
                Write-Log "  $($letter): not available" -Level DEBUG
            }
        }
        Write-Separator
    } else {
        Write-Log "No suitable target drive found!" -Level ERROR
        $issues += "No target drive with sufficient space (checked: $($Script:CandidateDrives -join ', '))"
    }

    # 4. Check if destination already exists
    if ($Script:DestPath -and (Test-Path $Script:DestPath)) {
        Write-Log "WARNING: $($Script:DestPath) already exists! Copy phase will merge/overwrite." -Level WARN
    } elseif ($Script:DestPath) {
        Write-Log "$($Script:DestPath) does not exist yet (will be created during Copy)" -Level DEBUG
    }

    # 5. Check if source is already a junction
    $item = Get-Item -Path $Script:SourcePath -Force -ErrorAction SilentlyContinue
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        Write-Log "$($Script:SourcePath) is ALREADY a junction/symlink! Migration may already be done." -Level WARN
        $junctionTarget = $item.Target
        Write-Log "  Current junction target: $junctionTarget" -Level WARN
        $issues += "$($Script:SourcePath) is already a junction"
    } else {
        Write-Log "$($Script:SourcePath) is a regular directory (expected)" -Level SUCCESS
    }

    # 6. Check for active user sessions (only relevant for full C:\Users migration)
    if (-not $Script:SingleDirMode) {
        Write-Log "Checking for active user sessions..." -Level INFO
        try {
            $sessions = query user 2>$null
            if ($sessions) {
                Write-Log "Active user sessions detected:" -Level WARN
                $sessions | ForEach-Object { Write-Log "  $_" -Level WARN }
                Write-Log "TIP: For best results, run Switch phase in Safe Mode" -Level WARN
            }
        } catch {
            Write-Log "Could not query user sessions (non-critical)" -Level DEBUG
        }
    } else {
        Write-Log "Single directory mode -- skipping user session check" -Level DEBUG
    }

    # 7. Check for common locked files
    Write-Log "Checking for potentially locked files..." -Level INFO
    if ($Script:SingleDirMode) {
        # In single-dir mode, check for NTUSER.DAT directly in the source
        $lockedIndicators = @(
            "$($Script:SourcePath)\NTUSER.DAT",
            "$($Script:SourcePath)\AppData\Local\Microsoft\Windows\UsrClass.dat"
        )
    } else {
        $lockedIndicators = @(
            "$($Script:SourcePath)\*\NTUSER.DAT",
            "$($Script:SourcePath)\*\AppData\Local\Microsoft\Windows\UsrClass.dat"
        )
    }
    foreach ($pattern in $lockedIndicators) {
        $matches = Get-Item -Path $pattern -Force -ErrorAction SilentlyContinue
        if ($matches) {
            Write-Log "  Registry hive files found (will be locked while users are logged in):" -Level WARN
            $matches | ForEach-Object { Write-Log "    $($_.FullName)" -Level DEBUG }
            if ($Script:SingleDirMode) {
                Write-Log "  TIP: Log out of this user profile or close apps before Switch phase" -Level WARN
            }
        }
    }

    Write-Separator

    if ($issues.Count -gt 0) {
        Write-Log "PRE-FLIGHT FAILED with $($issues.Count) issue(s):" -Level ERROR
        $issues | ForEach-Object { Write-Log "  - $_" -Level ERROR }
        return $false
    } else {
        Write-Log "ALL PRE-FLIGHT CHECKS PASSED" -Level SUCCESS
        Write-Log "Target: $($Script:SourcePath) --> $($Script:DestPath)" -Level SUCCESS
        return $true
    }
}

# ============================================================================
# PHASE 1: COPY (Robocopy)
# ============================================================================
function Start-CopyPhase {
    param([bool]$IsDryRun = $false)

    Write-Banner "PHASE 1: COPY $(if ($IsDryRun) {'(DRY RUN)'})"

    if ($IsDryRun) {
        Write-Log "DRY RUN: No files will actually be copied" -Level WARN
        Write-Log "DRY RUN: Would copy $($Script:SourcePath) -> $($Script:DestPath)" -Level INFO
        Write-Log "DRY RUN: Robocopy would be invoked with /MIR /COPYALL /SEC /XJ flags" -Level DEBUG
        Write-Log "DRY RUN: Excluded junction points to avoid circular copies" -Level DEBUG

        # Show what WOULD be copied using Robocopy /L (list-only)
        Write-Log "DRY RUN: Running Robocopy in list-only mode to preview..." -Level INFO
        $robocopyArgs = @(
            $Script:SourcePath,
            $Script:DestPath,
            "/E",           # Copy subdirectories including empty ones
            "/COPYALL",     # Copy ALL file info (equivalent to /COPY:DATSOU)
            "/XJ",          # Exclude junction points (CRITICAL - avoids infinite loops)
            "/R:0",         # No retries in dry run
            "/W:0",         # No wait between retries
            "/L",           # LIST ONLY - don't actually copy
            "/NP",          # No progress percentage
            "/LOG:$($Script:RobocopyLog)"
        )

        Write-Log "DRY RUN: robocopy $($robocopyArgs -join ' ')" -Level DEBUG
        $result = & robocopy @robocopyArgs
        $exitCode = $LASTEXITCODE
        Write-Log "DRY RUN: Robocopy list-only exit code: $exitCode" -Level DEBUG
        Write-Log "DRY RUN: Full robocopy output saved to $($Script:RobocopyLog)" -Level INFO

        # Decode robocopy exit code
        Show-RobocopyExitCode -Code $exitCode
        return
    }

    # Actual copy
    Write-Log "Starting Robocopy mirror from $($Script:SourcePath) to $($Script:DestPath)..." -Level INFO
    Write-Log "This may take a LONG time depending on folder size. Please be patient." -Level WARN
    Write-Log "You can monitor progress in: $($Script:RobocopyLog)" -Level INFO

    $robocopyArgs = @(
        $Script:SourcePath,
        $Script:DestPath,
        "/E",           # Copy subdirectories including empty ones
        "/COPYALL",     # Copy ALL file info
        "/DCOPY:DAT",   # Copy directory timestamps
        "/XJ",          # Exclude junction points (CRITICAL)
        "/R:3",         # Retry 3 times on failed copies
        "/W:5",         # Wait 5 seconds between retries
        "/MT:16",       # Multi-threaded (16 threads)
        "/NP",          # No progress percentage (cleaner log)
        "/V",           # Verbose output
        "/LOG:$($Script:RobocopyLog)",
        "/TEE"          # Output to console AND log file
    )

    Write-Log "Robocopy command: robocopy $($robocopyArgs -join ' ')" -Level DEBUG
    Write-Host ""

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    & robocopy @robocopyArgs
    $exitCode = $LASTEXITCODE
    $stopwatch.Stop()

    Write-Host ""
    Write-Log "Robocopy completed in $($stopwatch.Elapsed.ToString('hh\:mm\:ss'))" -Level INFO
    Write-Log "Robocopy exit code: $exitCode" -Level INFO
    Show-RobocopyExitCode -Code $exitCode

    # Save state
    Save-State @{
        Phase          = "CopyComplete"
        Timestamp      = (Get-Date -Format "o")
        TargetDrive    = $Script:SelectedDrive
        DestPath       = $Script:DestPath
        RobocopyExit   = $exitCode
        Duration       = $stopwatch.Elapsed.ToString()
        RobocopyLog    = $Script:RobocopyLog
    }

    if ($exitCode -le 3) {
        Write-Log "Copy phase completed SUCCESSFULLY" -Level SUCCESS
        Write-Log "NEXT STEP: Run with -Mode Verify to check integrity" -Level INFO
    } elseif ($exitCode -le 7) {
        Write-Log "Copy completed with some mismatches or extra files (may be OK)" -Level WARN
        Write-Log "NEXT STEP: Run with -Mode Verify, then review any differences" -Level WARN
    } else {
        Write-Log "Copy had ERRORS. Review the log: $($Script:RobocopyLog)" -Level ERROR
        Write-Log "DO NOT proceed to Switch phase until errors are resolved!" -Level ERROR
    }
}

function Show-RobocopyExitCode {
    param([int]$Code)
    $meanings = @{
        0 = "No files were copied. No failure. No mismatch. (Source and dest are in sync)"
        1 = "One or more files were copied successfully."
        2 = "Extra files or directories were detected (in dest, not in source)."
        3 = "Files were copied + extra files detected."
        4 = "Mismatched files or directories were detected."
        5 = "Files were copied + mismatches found."
        6 = "Extra files + mismatches found."
        7 = "Files copied + extra files + mismatches."
        8 = "Some files or directories could not be copied (ERRORS)."
        16 = "Serious error. No files were copied. Usage error or insufficient access."
    }

    if ($meanings.ContainsKey($Code)) {
        Write-Log "  Meaning: $($meanings[$Code])" -Level DEBUG
    } else {
        Write-Log "  Exit code $Code is a combination of flags (see Robocopy docs)" -Level DEBUG
    }

    if ($Code -ge 8) {
        Write-Log "  EXIT CODE >= 8 INDICATES ERRORS - investigate before proceeding!" -Level ERROR
    }
}

# ============================================================================
# PHASE 2: VERIFY
# ============================================================================
function Start-VerifyPhase {
    Write-Banner "PHASE 2: VERIFY"

    if (-not (Test-Path $Script:DestPath)) {
        Write-Log "$($Script:DestPath) does not exist! Run -Mode Copy first." -Level ERROR
        return $false
    }

    Write-Log "Comparing directory structures..." -Level INFO

    # Count files and directories
    Write-Log "Counting source files ($($Script:SourcePath))..." -Level INFO
    $sourceFiles = Get-ChildItem -Path $Script:SourcePath -Recurse -Force -ErrorAction SilentlyContinue
    $sourceFileCount = ($sourceFiles | Where-Object { -not $_.PSIsContainer }).Count
    $sourceDirCount  = ($sourceFiles | Where-Object { $_.PSIsContainer }).Count
    $sourceTotalSize  = ($sourceFiles | Where-Object { -not $_.PSIsContainer } |
        Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum

    Write-Log "  Source: $sourceFileCount files, $sourceDirCount directories, $([math]::Round($sourceTotalSize/1GB,2)) GB" -Level INFO

    Write-Log "Counting destination files ($($Script:DestPath))..." -Level INFO
    $destFiles = Get-ChildItem -Path $Script:DestPath -Recurse -Force -ErrorAction SilentlyContinue
    $destFileCount = ($destFiles | Where-Object { -not $_.PSIsContainer }).Count
    $destDirCount  = ($destFiles | Where-Object { $_.PSIsContainer }).Count
    $destTotalSize  = ($destFiles | Where-Object { -not $_.PSIsContainer } |
        Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum

    Write-Log "  Dest:   $destFileCount files, $destDirCount directories, $([math]::Round($destTotalSize/1GB,2)) GB" -Level INFO

    Write-Separator

    # Compare
    $fileDiff = $sourceFileCount - $destFileCount
    $dirDiff  = $sourceDirCount - $destDirCount
    $sizeDiff = $sourceTotalSize - $destTotalSize

    if ([math]::Abs($fileDiff) -le 5 -and [math]::Abs($sizeDiff) -lt 100MB) {
        Write-Log "VERIFICATION PASSED - file counts and sizes are within tolerance" -Level SUCCESS
        Write-Log "  File difference: $fileDiff (tolerance: +/- 5)" -Level DEBUG
        Write-Log "  Size difference: $([math]::Round($sizeDiff/1MB,2)) MB (tolerance: 100 MB)" -Level DEBUG
        Write-Log "  (Small differences are normal due to locked/temp files)" -Level DEBUG
    } else {
        Write-Log "VERIFICATION WARNING - notable differences detected:" -Level WARN
        Write-Log "  File count difference: $fileDiff" -Level WARN
        Write-Log "  Directory count difference: $dirDiff" -Level WARN
        Write-Log "  Size difference: $([math]::Round($sizeDiff/1MB,2)) MB" -Level WARN
        Write-Log "  This may be due to locked files. Consider re-running Copy in Safe Mode." -Level WARN
    }

    # Robocopy verify (compare only, no copy)
    Write-Log "Running Robocopy comparison (no changes)..." -Level INFO
    $verifyLog = Join-Path $Script:LogDir "verify_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    & robocopy $Script:SourcePath $Script:DestPath /E /L /NP /LOG:$verifyLog /XJ 2>$null
    $verifyExit = $LASTEXITCODE
    Write-Log "Robocopy verify exit code: $verifyExit" -Level INFO
    Show-RobocopyExitCode -Code $verifyExit
    Write-Log "Detailed comparison log: $verifyLog" -Level INFO

    if ($verifyExit -le 3) {
        Write-Log "NEXT STEP: Run with -Mode Switch (IN SAFE MODE!) to finalize migration" -Level SUCCESS
        return $true
    } else {
        Write-Log "Differences found. Review $verifyLog before proceeding." -Level WARN
        return $false
    }
}

# ============================================================================
# PHASE 3: SWITCH (the dangerous part)
# ============================================================================
function Start-SwitchPhase {
    param(
        [bool]$IsDryRun = $false,
        [bool]$IsAutoResume = $false,
        [bool]$SkipSafeMode = $false
    )

    Write-Banner "PHASE 3: SWITCH $(if ($IsDryRun) {'(DRY RUN)'} elseif ($IsAutoResume) {'(AUTO-RESUME)'} else {''})"

    Write-Log "This phase will:" -Level WARN
    if ($Script:SingleDirMode) {
        Write-Log "  1. Rename $($Script:SourcePath) -> $($Script:BackupName)" -Level WARN
        Write-Log "  2. Create a junction: $($Script:SourcePath) -> $($Script:DestPath)" -Level WARN
    } else {
        Write-Log "  1. Ensure system is in Safe Mode (or reboot into it)" -Level WARN
        Write-Log "  2. Rename C:\Users -> C:\Users.old" -Level WARN
        Write-Log "  3. Create a junction: C:\Users -> $($Script:DestPath)" -Level WARN
        Write-Log "  4. Remove Safe Mode boot flag and reboot to normal" -Level WARN
    }
    Write-Log "" -Level INFO

    if ($IsDryRun) {
        # --- DRY RUN ---
        if ($Script:SingleDirMode) {
            Write-Log "DRY RUN: SINGLE DIRECTORY MODE -- Safe Mode is NOT required." -Level INFO
            Write-Log "DRY RUN: Would rename $($Script:SourcePath) -> $($Script:BackupName)" -Level INFO
            Write-Log "DRY RUN: Would create junction $($Script:SourcePath) -> $($Script:DestPath)" -Level INFO
            Write-Log "DRY RUN: No reboot required." -Level INFO
        } else {
            Write-Log "DRY RUN: Checking Safe Mode status..." -Level INFO
            $inSafeMode = Test-InSafeMode
            Write-Log "DRY RUN: Currently in Safe Mode: $inSafeMode" -Level INFO
            if (-not $inSafeMode) {
                Write-Log "DRY RUN: Would check BitLocker status on C:" -Level INFO
                Write-Log "DRY RUN: Would create scheduled task '$($Script:SafeModeTaskName)' for auto-resume" -Level INFO
                Write-Log "DRY RUN: Would run 'bcdedit /set {current} safeboot minimal'" -Level INFO
                Write-Log "DRY RUN: Would reboot into Safe Mode, then auto-run the switch" -Level INFO
            }
            Write-Log "DRY RUN: Would rename C:\Users -> C:\Users.old" -Level INFO
            Write-Log "DRY RUN: Would create junction C:\Users -> $($Script:DestPath)" -Level INFO
            Write-Log "DRY RUN: Would run 'bcdedit /deletevalue {current} safeboot' to restore normal boot" -Level INFO
            Write-Log "DRY RUN: Would remove scheduled task and reboot to normal mode" -Level INFO
        }
        Write-Log "DRY RUN: No changes made." -Level INFO
        return
    }

    # --- ACTUAL SWITCH ---

    # Safety gate: confirm destination exists
    if (-not (Test-Path $Script:DestPath)) {
        Write-Log "ABORT: $($Script:DestPath) does not exist! Run -Mode Copy first." -Level ERROR
        return
    }

    # Safety gate: check we're not already a junction
    $item = Get-Item -Path $Script:SourcePath -Force -ErrorAction SilentlyContinue
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        Write-Log "C:\Users is already a junction. Migration appears complete." -Level WARN
        # Clean up Safe Mode artifacts if we're here from auto-resume
        if ($IsAutoResume -or (Test-InSafeMode)) {
            Write-Log "Cleaning up Safe Mode configuration..." -Level INFO
            Remove-SafeModeBoot
            Remove-SafeModeResumeTask
            Write-Log "Rebooting to normal mode in 10 seconds..." -Level INFO
            Start-Sleep -Seconds 10
            Restart-Computer -Force
        }
        return
    }

    # ---- SINGLE DIRECTORY MODE: skip Safe Mode entirely ----
    if ($Script:SingleDirMode) {
        Write-Log "SINGLE DIRECTORY MODE: Safe Mode is NOT required." -Level SUCCESS
        Write-Log "Migrating: $($Script:SourcePath) -> $($Script:DestPath)" -Level INFO

        # Confirmation
        Write-Host ""
        Write-Host "  =============================================" -ForegroundColor Yellow
        Write-Host "     SINGLE DIRECTORY SWITCH" -ForegroundColor Yellow
        Write-Host "     Renaming: $($Script:SourcePath) -> $($Script:BackupName)" -ForegroundColor Yellow
        Write-Host "     Junction: $($Script:SourcePath) -> $($Script:DestPath)" -ForegroundColor Yellow
        Write-Host "  =============================================" -ForegroundColor Yellow
        Write-Host ""
        Write-Log "NOTE: If files in this directory are in use, the rename may fail." -Level WARN
        Write-Log "Close any applications using files in $($Script:SourcePath) first." -Level WARN
        Write-Host ""
        if ($AutoConfirm) {
            Write-Log "AutoConfirm: skipping interactive confirmation for Switch." -Level INFO
        } else {
            $confirm = Read-Host "  Type 'YES-SWITCH' to proceed (anything else cancels)"
            if ($confirm -ne "YES-SWITCH") {
                Write-Log "Switch CANCELLED by user." -Level WARN
                return
            }
        }

        # Perform the switch (2 steps, no Safe Mode cleanup needed)
        Write-Log "!!! PERFORMING SINGLE-DIRECTORY SWITCH NOW !!!" -Level PHASE
        $dirLeaf = Split-Path $Script:SourcePath -Leaf

        # Step 1: Rename source -> source.old
        Write-Log "Step 1/2: Renaming $($Script:SourcePath) -> $($Script:BackupName)..." -Level INFO
        try {
            $parentDir = Split-Path $Script:SourcePath -Parent
            $renameResult = cmd /c "rename `"$($Script:SourcePath)`" `"$($dirLeaf).old`"" 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Log "FAILED to rename! Error: $renameResult" -Level ERROR
                Write-Log "Files may be locked. Close applications using this directory and retry." -Level ERROR
                Write-Log "NO CHANGES WERE MADE. System is still intact." -Level WARN
                return
            }
            Write-Log "  Renamed to $($Script:BackupName) successfully" -Level SUCCESS
        } catch {
            Write-Log "EXCEPTION renaming directory: $_" -Level ERROR
            Write-Log "NO CHANGES WERE MADE." -Level WARN
            return
        }

        # Step 2: Create junction
        Write-Log "Step 2/2: Creating junction $($Script:SourcePath) -> $($Script:DestPath)..." -Level INFO
        try {
            $junctionResult = cmd /c "mklink /J `"$($Script:SourcePath)`" `"$($Script:DestPath)`"" 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Log "FAILED to create junction! Error: $junctionResult" -Level ERROR
                # Auto-rollback
                Write-Log "Attempting automatic rollback..." -Level WARN
                $rollbackResult = cmd /c "rename `"$($Script:BackupName)`" `"$dirLeaf`"" 2>&1
                if ($LASTEXITCODE -eq 0) {
                    Write-Log "  Auto-rollback succeeded. Original directory restored." -Level SUCCESS
                } else {
                    Write-Log "  Auto-rollback FAILED: $rollbackResult" -Level ERROR
                    Write-Log "  MANUAL FIX: rename '$($Script:BackupName)' back to '$dirLeaf'" -Level ERROR
                }
                return
            }
            Write-Log "  Junction created: $($Script:SourcePath) -> $($Script:DestPath)" -Level SUCCESS
        } catch {
            Write-Log "EXCEPTION creating junction: $_" -Level ERROR
            Write-Log "CRITICAL: Run -Mode Rollback immediately!" -Level ERROR
            return
        }

        # Save success state
        Save-State @{
            Phase          = "SwitchComplete"
            Timestamp      = (Get-Date -Format "o")
            TargetDrive    = $Script:SelectedDrive
            DestPath       = $Script:DestPath
            OldPath        = $Script:BackupName
            Junction       = "$($Script:SourcePath) -> $($Script:DestPath)"
            SingleDirMode  = $true
            SourceDirectory = $Script:SourcePath
        }

        Write-Log "SINGLE-DIRECTORY SWITCH COMPLETED SUCCESSFULLY!" -Level SUCCESS
        Write-Separator
        Write-Log "$($Script:SourcePath) now points to $($Script:DestPath) via junction" -Level SUCCESS
        Write-Log "Original data preserved at $($Script:BackupName)" -Level INFO
        Write-Log "" -Level INFO
        Write-Log "NEXT STEPS:" -Level INFO
        Write-Log "  1. Test that applications work normally with the new location" -Level INFO
        Write-Log "  2. If something is wrong: run -Mode Rollback -SourceDirectory `"$($Script:SourcePath)`"" -Level INFO
        Write-Log "  3. After thorough testing, you can delete $($Script:BackupName) to reclaim space" -Level WARN
        Write-Log "  4. Once confident, you can migrate the full C:\Users folder (without -SourceDirectory)" -Level INFO
        return
    }

    # ---- FULL C:\Users MODE: SAFE MODE CHECK ----
    $inSafeMode = Test-InSafeMode
    $safeModeType = Get-SafeModeType

    if ($inSafeMode) {
        Write-Log "SAFE MODE DETECTED: $safeModeType" -Level SUCCESS
        Write-Log "System is in Safe Mode -- proceeding with switch operation." -Level SUCCESS
    } elseif ($SkipSafeMode) {
        Write-Log "WARNING: Not in Safe Mode, but -SkipSafeModeReboot was specified." -Level WARN
        Write-Log "Locked files may prevent the rename from succeeding!" -Level WARN

        Write-Host ""
        $skipConfirm = Read-Host "  You are NOT in Safe Mode. Type 'FORCE-SWITCH' to proceed anyway (risky!)"
        if ($skipConfirm -ne "FORCE-SWITCH") {
            Write-Log "Switch CANCELLED. Run without -SkipSafeModeReboot to use Safe Mode." -Level WARN
            return
        }
        Write-Log "User chose to force switch without Safe Mode." -Level WARN
    } else {
        # Not in Safe Mode and not skipping -- initiate Safe Mode reboot
        Write-Log "NOT in Safe Mode. The switch requires Safe Mode to avoid locked files." -Level WARN
        Write-Log "" -Level INFO
        Write-Log "The script will:" -Level INFO
        Write-Log "  1. Configure your PC to boot into Safe Mode" -Level INFO
        Write-Log "  2. Create a scheduled task to auto-resume the switch after reboot" -Level INFO
        Write-Log "  3. Reboot your PC" -Level INFO
        Write-Log "  4. Complete the switch in Safe Mode" -Level INFO
        Write-Log "  5. Remove Safe Mode flag and reboot back to normal" -Level INFO
        Write-Log "" -Level INFO

        $safeModeResult = Start-SafeModePrep
        if ($safeModeResult) {
            # Reboot is happening -- exit the script
            return
        } else {
            Write-Log "Safe Mode preparation was cancelled or failed." -Level WARN
            Write-Log "To force the switch without Safe Mode (risky):" -Level INFO
            Write-Log "  .\Move-UsersFolder.ps1 -Mode Switch -SkipSafeModeReboot" -Level INFO
            return
        }
    }

    # ---- CONFIRMATION (skip if auto-resume from scheduled task) ----
    if (-not $IsAutoResume) {
        Write-Host ""
        Write-Host "  =============================================" -ForegroundColor Red
        Write-Host "     ARE YOU SURE YOU WANT TO PROCEED?" -ForegroundColor Red
        Write-Host "     Renaming C:\Users -> C:\Users.old" -ForegroundColor Red
        Write-Host "     Junction:  C:\Users -> $($Script:DestPath)" -ForegroundColor Red
        Write-Host "  =============================================" -ForegroundColor Red
        Write-Host ""
        $confirm = Read-Host "  Type 'YES-SWITCH' to proceed (anything else cancels)"

        if ($confirm -ne "YES-SWITCH") {
            Write-Log "Switch CANCELLED by user." -Level WARN
            # If we're in Safe Mode, offer to reboot back to normal
            if ($inSafeMode) {
                Write-Log "Removing Safe Mode boot flag so next reboot is normal..." -Level INFO
                Remove-SafeModeBoot
                Remove-SafeModeResumeTask
            }
            return
        }
    } else {
        Write-Log "AUTO-RESUME: Skipping interactive confirmation (triggered by scheduled task)" -Level INFO
        # Brief pause so any services finish starting
        Write-Log "Waiting 15 seconds for system to stabilize after Safe Mode boot..." -Level INFO
        Start-Sleep -Seconds 15
    }

    # ---- PERFORM THE SWITCH ----
    Write-Log "!!! PERFORMING SWITCH NOW !!!" -Level PHASE

    # Step 1: Rename C:\Users -> C:\Users.old
    Write-Log "Step 1/3: Renaming C:\Users to C:\Users.old..." -Level INFO
    try {
        $renameResult = cmd /c "rename `"$Script:SourcePath`" Users.old" 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "FAILED to rename C:\Users! Error: $renameResult" -Level ERROR
            if ($inSafeMode) {
                Write-Log "Even in Safe Mode, some files are locked. This is unusual." -Level ERROR
                Write-Log "Try: Safe Mode with Command Prompt, or Windows Recovery Environment." -Level ERROR
            } else {
                Write-Log "Files are locked. You need Safe Mode for this operation." -Level ERROR
            }
            Write-Log "NO CHANGES WERE MADE. System is still intact." -Level WARN
            # If auto-resume, remove safe mode flag so user isn't stuck
            if ($IsAutoResume) {
                Write-Log "Removing Safe Mode boot flag to prevent boot loop..." -Level WARN
                Remove-SafeModeBoot
                Remove-SafeModeResumeTask
                Save-State @{
                    Phase     = "SwitchFailed_RenameFailed"
                    Timestamp = (Get-Date -Format "o")
                    Error     = "$renameResult"
                    TargetDrive = $Script:SelectedDrive
                    DestPath  = $Script:DestPath
                }
                Write-Log "Rebooting to normal mode in 30 seconds..." -Level WARN
                Write-Log "After reboot, check logs and run -Mode Status for details." -Level INFO
                Start-Sleep -Seconds 30
                Restart-Computer -Force
            }
            return
        }
        Write-Log "  C:\Users renamed to C:\Users.old successfully" -Level SUCCESS
    } catch {
        Write-Log "EXCEPTION renaming C:\Users: $_" -Level ERROR
        Write-Log "NO CHANGES WERE MADE. System is still intact." -Level WARN
        if ($IsAutoResume) {
            Remove-SafeModeBoot
            Remove-SafeModeResumeTask
            Start-Sleep -Seconds 30
            Restart-Computer -Force
        }
        return
    }

    # Step 2: Create junction C:\Users -> target
    Write-Log "Step 2/3: Creating junction C:\Users -> $($Script:DestPath)..." -Level INFO
    try {
        $junctionResult = cmd /c "mklink /J `"$Script:SourcePath`" `"$Script:DestPath`"" 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Log "FAILED to create junction! Error: $junctionResult" -Level ERROR
            Write-Log "CRITICAL: C:\Users is currently renamed to C:\Users.old!" -Level ERROR

            # Attempt automatic rollback of the rename
            Write-Log "Attempting automatic rollback (restoring C:\Users.old -> C:\Users)..." -Level WARN
            $rollbackResult = cmd /c "rename `"$Script:BackupName`" Users" 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Log "  Auto-rollback succeeded. C:\Users is restored." -Level SUCCESS
            } else {
                Write-Log "  Auto-rollback FAILED: $rollbackResult" -Level ERROR
                Write-Log "  MANUAL FIX NEEDED: rename C:\Users.old to C:\Users" -Level ERROR
            }

            Save-State @{
                Phase       = "SwitchFailed_JunctionError"
                Timestamp   = (Get-Date -Format "o")
                TargetDrive = $Script:SelectedDrive
                DestPath    = $Script:DestPath
                Error       = "$junctionResult"
            }

            if ($IsAutoResume) {
                Remove-SafeModeBoot
                Remove-SafeModeResumeTask
                Start-Sleep -Seconds 30
                Restart-Computer -Force
            }
            return
        }
        Write-Log "  Junction created: C:\Users -> $($Script:DestPath)" -Level SUCCESS
    } catch {
        Write-Log "EXCEPTION creating junction: $_" -Level ERROR
        Write-Log "CRITICAL: Run -Mode Rollback immediately!" -Level ERROR

        Save-State @{
            Phase       = "SwitchFailed_Exception"
            Timestamp   = (Get-Date -Format "o")
            TargetDrive = $Script:SelectedDrive
            DestPath    = $Script:DestPath
            Error       = "$_"
        }

        if ($IsAutoResume) {
            Remove-SafeModeBoot
            Remove-SafeModeResumeTask
            Start-Sleep -Seconds 30
            Restart-Computer -Force
        }
        return
    }

    # Step 3: Clean up Safe Mode and reboot to normal
    Write-Log "Step 3/3: Cleaning up Safe Mode configuration..." -Level INFO
    Remove-SafeModeBoot
    Remove-SafeModeResumeTask

    # Save success state
    Save-State @{
        Phase       = "SwitchComplete"
        Timestamp   = (Get-Date -Format "o")
        TargetDrive = $Script:SelectedDrive
        DestPath    = $Script:DestPath
        OldPath     = $Script:BackupName
        Junction    = "$Script:SourcePath -> $Script:DestPath"
    }

    Write-Log "SWITCH COMPLETED SUCCESSFULLY!" -Level SUCCESS
    Write-Separator
    Write-Log "C:\Users now points to $($Script:DestPath) via junction" -Level SUCCESS
    Write-Log "Original data is preserved at C:\Users.old" -Level INFO
    Write-Log "" -Level INFO

    if ($inSafeMode -or $IsAutoResume) {
        Write-Log "Rebooting to NORMAL mode in 15 seconds..." -Level PHASE
        Write-Log "After reboot, verify everything works normally." -Level INFO
        Write-Log "If something is wrong: reboot into Safe Mode and run -Mode Rollback" -Level WARN
        Write-Log "After days/weeks of testing, you can delete C:\Users.old to reclaim space." -Level WARN
        Start-Sleep -Seconds 15
        Restart-Computer -Force
    } else {
        Write-Log "NEXT STEPS:" -Level INFO
        Write-Log "  1. Reboot and test that everything works normally" -Level INFO
        Write-Log "  2. If something is wrong: run -Mode Rollback" -Level INFO
        Write-Log "  3. After thorough testing (days/weeks), you can delete C:\Users.old" -Level INFO
        Write-Log "     to reclaim disk space (DO NOT rush this!)" -Level WARN
    }
}

# ============================================================================
# ROLLBACK
# ============================================================================
function Start-RollbackPhase {
    $rollbackLabel = if ($Script:SingleDirMode) { $Script:SourcePath } else { "C:\Users" }
    $dirLeaf = Split-Path $Script:SourcePath -Leaf

    Write-Banner "ROLLBACK $(if ($Script:SingleDirMode) {'(SINGLE DIRECTORY)'})"

    Write-Log "Attempting to undo the Switch phase for $rollbackLabel..." -Level WARN

    # Check current state
    $isJunction = $false
    $hasBackup  = Test-Path $Script:BackupName

    if (Test-Path $Script:SourcePath) {
        $item = Get-Item -Path $Script:SourcePath -Force -ErrorAction SilentlyContinue
        $isJunction = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
    }

    Write-Log "Current state:" -Level INFO
    Write-Log "  $rollbackLabel exists:       $(Test-Path $Script:SourcePath)" -Level INFO
    Write-Log "  $rollbackLabel is junction:  $isJunction" -Level INFO
    Write-Log "  $($Script:BackupName) exists:   $hasBackup" -Level INFO
    Write-Log "  $($Script:DestPath) exists:  $(Test-Path $Script:DestPath)" -Level INFO
    Write-Separator

    if (-not $isJunction -and -not $hasBackup) {
        Write-Log "Nothing to roll back. $rollbackLabel appears to be in its original state." -Level WARN
        return
    }

    # Interactive confirmation
    Write-Host ""
    $confirm = Read-Host "  Type 'YES-ROLLBACK' to restore original $rollbackLabel (anything else cancels)"
    if ($confirm -ne "YES-ROLLBACK") {
        Write-Log "Rollback CANCELLED by user." -Level WARN
        return
    }

    # Step 1: Remove junction
    if ($isJunction) {
        Write-Log "Step 1: Removing junction at $rollbackLabel..." -Level INFO
        try {
            # Use cmd to remove junction (rmdir on a junction only removes the link, not target data)
            $removeResult = cmd /c "rmdir `"$($Script:SourcePath)`"" 2>&1
            if (Test-Path $Script:SourcePath) {
                Write-Log "WARNING: Junction may not have been removed. Trying alternative..." -Level WARN
                [System.IO.Directory]::Delete($Script:SourcePath)
            }
            Write-Log "  Junction removed" -Level SUCCESS
        } catch {
            Write-Log "FAILED to remove junction: $_" -Level ERROR
            Write-Log "Try manually: rmdir `"$($Script:SourcePath)`" (from elevated cmd)" -Level ERROR
            return
        }
    }

    # Step 2: Rename .old back to original
    if ($hasBackup) {
        Write-Log "Step 2: Restoring $($Script:BackupName) -> $rollbackLabel..." -Level INFO
        try {
            $renameResult = cmd /c "rename `"$($Script:BackupName)`" `"$dirLeaf`"" 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Log "FAILED to rename: $renameResult" -Level ERROR
                return
            }
            Write-Log "  $($Script:BackupName) restored to $rollbackLabel" -Level SUCCESS
        } catch {
            Write-Log "EXCEPTION during restore: $_" -Level ERROR
            return
        }
    }

    Save-State @{
        Phase          = "RolledBack"
        Timestamp      = (Get-Date -Format "o")
        TargetDrive    = $Script:SelectedDrive
        DestPath       = $Script:DestPath
        SingleDirMode  = $Script:SingleDirMode
    }

    Write-Log "ROLLBACK COMPLETE!" -Level SUCCESS
    Write-Log "$rollbackLabel has been restored to its original location." -Level SUCCESS
    Write-Log "$($Script:DestPath) still contains the copy (you can delete it manually if desired)." -Level INFO
    if (-not $Script:SingleDirMode) {
        Write-Log "Reboot recommended to ensure all services pick up the change." -Level WARN
    }
}

# ============================================================================
# STATUS
# ============================================================================
function Show-Status {
    $statusLabel = if ($Script:SingleDirMode) { $Script:SourcePath } else { "C:\Users" }
    Write-Banner "MIGRATION STATUS $(if ($Script:SingleDirMode) {'(SINGLE DIRECTORY)'})"

    # File system state
    $sourceExists = Test-Path $Script:SourcePath
    $destExists   = Test-Path $Script:DestPath
    $backupExists = Test-Path $Script:BackupName

    $isJunction = $false
    if ($sourceExists) {
        $item = Get-Item -Path $Script:SourcePath -Force -ErrorAction SilentlyContinue
        $isJunction = ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
    }

    Write-Log "File System State:" -Level INFO
    Write-Log "  $statusLabel exists:       $sourceExists" -Level INFO
    Write-Log "  $statusLabel is junction:  $isJunction" -Level INFO
    if ($isJunction) {
        $target = (Get-Item $Script:SourcePath -Force).Target
        Write-Log "  $statusLabel target:       $target" -Level INFO
    }
    Write-Log "  $($Script:DestPath) exists:  $destExists" -Level INFO
    Write-Log "  $($Script:BackupName) exists:   $backupExists" -Level INFO

    Write-Separator

    # Saved state
    $state = Get-State
    if ($state) {
        Write-Log "Last Saved State:" -Level INFO
        Write-Log "  Phase:       $($state.Phase)" -Level INFO
        Write-Log "  Timestamp:   $($state.Timestamp)" -Level INFO
        Write-Log "  Target Drive: $($state.TargetDrive):" -Level INFO
        if ($state.DestPath) {
            Write-Log "  Dest Path:   $($state.DestPath)" -Level INFO
        }
        if ($state.Error) {
            Write-Log "  Error:       $($state.Error)" -Level ERROR
        }
        if ($state.RobocopyExit) {
            Write-Log "  Robocopy Exit: $($state.RobocopyExit)" -Level DEBUG
        }
    } else {
        Write-Log "No saved migration state found." -Level WARN
    }

    Write-Separator

    # Interpretation
    if ($isJunction -and $destExists) {
        Write-Log "STATUS: Migration appears COMPLETE." -Level SUCCESS
        Write-Log "$statusLabel is a junction pointing to $($Script:DestPath)." -Level SUCCESS
        if ($backupExists) {
            Write-Log "Original data still preserved at $($Script:BackupName)." -Level INFO
        }
    } elseif ($backupExists -and -not $sourceExists) {
        Write-Log "STATUS: BROKEN STATE - $statusLabel is missing, $($Script:BackupName) exists!" -Level ERROR
        $rollbackCmd = if ($Script:SingleDirMode) { "-Mode Rollback -SourceDirectory `"$($Script:SourcePath)`"" } else { "-Mode Rollback" }
        Write-Log "Run $rollbackCmd to restore." -Level ERROR
    } elseif ($destExists -and $sourceExists -and -not $isJunction) {
        Write-Log "STATUS: Copy exists at $($Script:DestPath) but switch not yet performed." -Level INFO
        $switchNote = if ($Script:SingleDirMode) { "" } else { " (in Safe Mode)" }
        Write-Log "Run -Mode Verify, then -Mode Switch$switchNote." -Level INFO
    } else {
        Write-Log "STATUS: No migration in progress." -Level INFO
    }

    # Show logs
    if (Test-Path $Script:LogDir) {
        Write-Separator
        Write-Log "Available Logs:" -Level INFO
        Get-ChildItem -Path $Script:LogDir -Filter "*.log" | Sort-Object LastWriteTime -Descending |
            Select-Object -First 5 | ForEach-Object {
                Write-Log "  $($_.Name)  ($([math]::Round($_.Length/1KB,1)) KB)" -Level DEBUG
            }
    }
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

Write-Host ""
$bannerTarget = if ($Script:DestPath) { $Script:DestPath } else { "(auto-detect)" }
$bannerSource = if ($Script:SingleDirMode) { $Script:SourcePath } else { "C:\Users" }
$bannerType   = if ($Script:SingleDirMode) { "SINGLE DIRECTORY (cautious)" } else { "FULL C:\Users" }
Write-Host "  ================================================================" -ForegroundColor Cyan
Write-Host "     Directory Migration Tool" -ForegroundColor White
Write-Host "     Source: $bannerSource" -ForegroundColor White
Write-Host "     Target: $bannerTarget" -ForegroundColor White
Write-Host "     Type:   $bannerType" -ForegroundColor White
Write-Host "     Mode:   $Mode" -ForegroundColor White
Write-Host "     Time:   $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Gray
Write-Host "     Log:    $($Script:LogFile)" -ForegroundColor Gray
Write-Host "  ================================================================" -ForegroundColor Cyan
Write-Host ""

Write-Log "Script started in $Mode mode" -Level INFO

switch ($Mode) {
    "DryRun" {
        Write-Log "*** DRY RUN MODE - NO CHANGES WILL BE MADE ***" -Level WARN
        Write-Host ""

        $preflight = Test-PreFlight
        if ($preflight) {
            Start-CopyPhase -IsDryRun $true
            Start-SwitchPhase -IsDryRun $true
        }

        Write-Separator
        Write-Log "DRY RUN COMPLETE. Review the output above." -Level SUCCESS
        Write-Log "To actually begin migration, run:" -Level INFO
        Write-Log '  .\Move-UsersFolder.ps1 -Mode Copy' -Level INFO
        Write-Log "  (then Verify, then Switch in Safe Mode)" -Level INFO
    }

    "Copy" {
        $preflight = Test-PreFlight
        if (-not $preflight) {
            Write-Log "ABORTING: Pre-flight checks failed. Fix issues above first." -Level ERROR
            exit 1
        }

        Write-Host ""
        if ($AutoConfirm) {
            Write-Log "AutoConfirm: skipping interactive confirmation for Copy." -Level INFO
        } else {
            $confirm = Read-Host "  Pre-flight passed. Type 'YES-COPY' to begin copying (anything else cancels)"
            if ($confirm -ne "YES-COPY") {
                Write-Log "Copy CANCELLED by user." -Level WARN
                exit 0
            }
        }

        Start-CopyPhase -IsDryRun $false
    }

    "Verify" {
        Start-VerifyPhase
    }

    "Switch" {
        Start-SwitchPhase -IsDryRun $false
    }

    "Rollback" {
        Start-RollbackPhase
    }

    "Status" {
        Show-Status
    }
}

Write-Host ""
Write-Log "Script finished. Full log: $($Script:LogFile)" -Level INFO
Write-Host ""
