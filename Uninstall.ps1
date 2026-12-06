#Requires -Version 5.1
<#
.SYNOPSIS
    Remove Onshape-style controls from SolidWorks.

.DESCRIPTION
    Reverses Install.ps1:
      * stops the installed AutoHotkey script and deletes the Startup shortcut
      * restores the shortcut registry keys from the newest revert point in
        .\backup (keys Install.ps1 created are deleted, keys it overwrote get
        their old values back)
      * removes %LOCALAPPDATA%\SW-Onshape-Controls

    SolidWorks must be closed, for the same reason as installation: it
    rewrites its shortcut table on exit.

    The backup .reg files are kept, so nothing is ever lost.

.PARAMETER BackupFile
    Specific revert .reg to replay. Default: newest customaccel-*.reg in
    .\backup.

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

$RepoRoot   = $PSScriptRoot
$BackupDir  = Join-Path $RepoRoot 'backup'
$InstallDir = Join-Path $env:LOCALAPPDATA 'SW-Onshape-Controls'
$InstallScript = Join-Path $InstallDir 'SolidWorksOnshapeControls.ahk'

function Say($Message, $Color = 'Gray') { Write-Host $Message -ForegroundColor $Color }
function Step($Message) { Write-Host ''; Write-Host "== $Message" -ForegroundColor Magenta }

function Invoke-Reg {
    # reg.exe writes "The operation completed successfully." to STDERR, which
    # PowerShell 5.1 escalates to a terminating NativeCommandError under
    # $ErrorActionPreference = 'Stop'. Swallow the streams and keep the exit code.
    param([string[]] $Arguments)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & reg.exe @Arguments *> $null
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
}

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

# ------------------------------------------------------- 1. stop the mouse layer
Step 'Mouse layer'
$stopped = 0
try {
    Get-CimInstance Win32_Process -Filter "Name='AutoHotkey64.exe'" -ErrorAction Stop |
        Where-Object { $_.CommandLine -and $_.CommandLine -like "*$InstallScript*" } |
        ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            $stopped++
        }
} catch {
    # CIM unavailable; fall through and just remove the files.
}
if ($stopped -gt 0) { Say "  stopped $stopped running script(s)" Green } else { Say '  nothing was running' DarkGray }

$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'SolidWorks Onshape Controls.lnk'
if (Test-Path $lnk) {
    Remove-Item -LiteralPath $lnk -Force
    Say '  removed Startup shortcut' Green
} else {
    Say '  no Startup shortcut' DarkGray
}

if (Test-Path $InstallDir) {
    Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    Say "  removed $InstallDir" Green
}

# ---------------------------------------------------------- 2. restore keyboard
Step 'Keyboard layer'

function Get-SolidWorksYear {
    $years = @()
    $root = 'HKCU:\Software\SolidWorks'
    if (Test-Path $root) {
        $years = @(Get-ChildItem $root -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.PSChildName -match '^SOLIDWORKS\s+(\d{4})$') { [int]$Matches[1] }
        })
    }
    if (-not $years) { return $null }
    return "$(($years | Measure-Object -Maximum).Maximum)"
}

$revertFile = $null
if ($BackupFile) {
    if (-not (Test-Path $BackupFile)) { throw "No such file: $BackupFile" }
    $revertFile = (Resolve-Path $BackupFile).Path
}
elseif (Test-Path $BackupDir) {
    $revertFile = Get-ChildItem $BackupDir -Filter 'customaccel-v*.reg' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1 -ExpandProperty FullName
}

if ($revertFile) {
    $rc = Invoke-Reg -Arguments @('import', $revertFile)
    if ($rc -ne 0) { throw "reg import failed for $revertFile (exit $rc)" }
    Say "  replayed $(Split-Path $revertFile -Leaf)" Green
    Say '  SolidWorks shortcuts are back to how they were before the install.' Green
}
else {
    $year = Get-SolidWorksYear
    Say '  No revert point found in .\backup - nothing was restored.' Yellow
    if ($year) {
        Say "  To clear the shortcuts by hand, delete the value keys under:" Yellow
        Say "    HKCU\Software\SolidWorks\SOLIDWORKS $year\Customization\tPlate0\Custom Accelerators\AddArray" DarkGray
    }
}

Step 'Done'
Say '  Start SolidWorks to confirm your old shortcuts are back.' DarkGray
