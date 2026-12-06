#Requires -Version 5.1
<#
.SYNOPSIS
    Remove Onshape-style controls from SolidWorks.

.DESCRIPTION
    Reverses Install.ps1:
      * stops the installed AutoHotkey script and deletes the Startup shortcut
      * replays the revert point in .\backup, which restores the shortcuts that
        were there before the install and deletes the ones it added
      * removes %LOCALAPPDATA%\SW-Onshape-Controls

    SolidWorks must be closed, for the same reason as installation: it
    rewrites its shortcut table on exit.

    The backup .reg files are kept, so nothing is ever lost.

.PARAMETER BackupFile
    Specific revert .reg to replay. Default: the revert point for the newest
    SolidWorks year that was installed.

.PARAMETER Force
    Continue even if SolidWorks is running.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Uninstall.ps1
#>
[CmdletBinding()]
param(
    [string] $BackupFile,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'

$RepoRoot = $PSScriptRoot
. (Join-Path $RepoRoot 'common.ps1')

$BackupDir     = Join-Path $RepoRoot 'backup'
$InstallDir    = Join-Path $env:LOCALAPPDATA 'SW-Onshape-Controls'

Say ''
Say '  Onshape Controls for SolidWorks - uninstall' Cyan
Say '  -------------------------------------------' DarkGray

# ------------------------------------------------------------------ preflight
if ((Get-Process SLDWORKS -ErrorAction SilentlyContinue) -and -not $Force) {
    Say ''
    Say '  SolidWorks is running. Close it and run this again.' Red
    Say '  (It rewrites its shortcut table on exit and would undo the restore.)' Red
    exit 1
}

# Resolve -BackupFile before anything is deleted, so a mistyped name cannot
# leave the machine half-uninstalled. Relative names are tried against the
# current directory, the repo root, and backup\.
$explicitRevert = $null
if ($BackupFile) {
    $candidates = @($BackupFile)
    if (-not [System.IO.Path]::IsPathRooted($BackupFile)) {
        $candidates += (Join-Path $RepoRoot $BackupFile)
        $candidates += (Join-Path $BackupDir $BackupFile)
    }
    $hit = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if (-not $hit) { throw "No such revert file: $BackupFile" }
    $explicitRevert = (Resolve-Path -LiteralPath $hit).Path
}

# ------------------------------------------------------- 1. stop the mouse layer
Step 'Mouse layer'
$stopped = 0
try {
    Get-CimInstance Win32_Process -Filter "Name='AutoHotkey64.exe'" -ErrorAction Stop |
        Where-Object { $_.CommandLine -and $_.CommandLine -like '*SolidWorksOnshapeControls.ahk*' } |
        ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            $stopped++
        }
} catch {
    # CIM unavailable; fall through and just remove the files.
}
if ($stopped -gt 0) { Say "  stopped $stopped running script(s)" Green } else { Say '  nothing was running' DarkGray }

$managedShortcut = Join-Path ([Environment]::GetFolderPath('Startup')) $ManagedShortcutName
if (Test-Path $managedShortcut) {
    Remove-Item -LiteralPath $managedShortcut -Force
    Say '  removed its Startup shortcut' Green
} else {
    Say '  it had no Startup shortcut' DarkGray
}

# Give back any Startup entry the installer set aside. Anything else in the
# Startup folder is the user's own copy and is deliberately left alone.
$restoredShortcuts = @(Restore-ScriptStartupShortcuts -BackupDir $BackupDir)
foreach ($restored in $restoredShortcuts) {
    Say "  restored your original Startup shortcut -> $restored" Green
}
if ($restoredShortcuts.Count -gt 0) {
    Say '  (it starts again at your next login)' DarkGray
}

if (Test-Path $InstallDir) {
    Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    Say "  removed $InstallDir" Green
}

# ---------------------------------------------------------- 2. restore keyboard
Step 'Keyboard layer'

$revertFile = $explicitRevert
if (-not $revertFile) {
    $points = @(Get-RevertPoints -BackupDir $BackupDir)
    if ($points.Count -gt 0) { $revertFile = $points[-1].FullName }   # newest: the year installed last
}

if ($revertFile) {
    $rc = Invoke-Reg -Arguments @('import', $revertFile)
    if ($rc -ne 0) { throw "reg import failed for $revertFile (exit $rc)" }
    Say "  replayed $(Split-Path $revertFile -Leaf)" Green
    Say '  SolidWorks shortcuts are back to how they were before the install.' Green

    $others = @(Get-RevertPoints -BackupDir $BackupDir | Where-Object { $_.FullName -ne $revertFile })
    if ($others.Count -gt 0) {
        Say ''
        Say '  NOTE: a revert point for another SolidWorks year is still here:' Yellow
        $others | ForEach-Object { Say ("    {0}" -f $_.Name) DarkGray }
        Say '  Run this script again with -BackupFile <name> to undo that one too.' Yellow
    }
}
else {
    Say '  No revert point found in .\backup - nothing was restored.' Yellow
    $year = $null
    try { $year = Get-SolidWorksYear } catch { $year = $null }
    if ($year) {
        Say '  To clear the shortcuts by hand, delete the value keys under:' Yellow
        Say "    HKCU\Software\SolidWorks\SOLIDWORKS $year\Customization\tPlate0\Custom Accelerators\AddArray" DarkGray
    }
}

Step 'Done'
Say '  Start SolidWorks to confirm your old shortcuts are back.' DarkGray
