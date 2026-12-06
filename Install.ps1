#Requires -Version 5.1
<#
.SYNOPSIS
    Install Onshape-style mouse and keyboard controls into SolidWorks.

.DESCRIPTION
    Two independent layers:

      Layer 1 - keyboard (native, no AutoHotkey)
        22 SolidWorks shortcuts written straight into the registry, in the
        same places Tools > Customize > Keyboard writes them. SolidWorks
        already knows not to fire shortcuts while you type in a text box,
        which is exactly why the letter keys are done this way.

      Layer 2 - mouse (AutoHotkey v2)
        right-drag rotate, middle-drag pan, Ctrl+Shift+arrow pan. The script
        is copied to %LOCALAPPDATA%\SW-Onshape-Controls, a Startup shortcut is
        created, and it is started immediately.

    SolidWorks rewrites its own shortcut table when it exits, so it MUST be
    closed while this runs. Before touching anything the installer records a
    revert point in .\backup, and Uninstall.ps1 replays it. Re-running the
    installer keeps the FIRST revert point for that SolidWorks year, so
    uninstalling after several installs still restores the pre-install state.

    No administrator rights are needed and nothing is installed system-wide.

.PARAMETER Version
    SolidWorks year to target (2024, 2025, 2026, ...). Default: newest found.

.PARAMETER DryRun
    Print every registry path and value that would be written, and change
    nothing at all - not even files.

.PARAMETER ExportReg
    Write .\build\onshape-keybinds-<version>.reg and exit, for people who would
    rather import the shortcuts by hand or hand them to a colleague.

.PARAMETER NoKeybinds
    Skip the keyboard layer and install only the mouse layer.

.PARAMETER NoAutostart
    Start AutoHotkey now, but do not add it to the Startup folder.

.PARAMETER Force
    Continue even if SolidWorks is running. Not recommended; SolidWorks will
    overwrite the shortcuts when it closes.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install.ps1 -DryRun -Version 2025
#>
[CmdletBinding()]
param(
    [string] $Version,
    [switch] $DryRun,
    [switch] $ExportReg,
    [switch] $NoKeybinds,
    [switch] $NoAutostart,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'

$RepoRoot = $PSScriptRoot
. (Join-Path $RepoRoot 'common.ps1')

$MapFile    = Join-Path $RepoRoot 'keybinds\onshape-keybinds.json'
$AhkSource  = Join-Path $RepoRoot 'ahk\SolidWorksOnshapeControls.ahk'
$BackupDir  = Join-Path $RepoRoot 'backup'
$BuildDir   = Join-Path $RepoRoot 'build'
$InstallDir = Join-Path $env:LOCALAPPDATA 'SW-Onshape-Controls'
$Stamp      = Get-Date -Format 'yyyyMMdd-HHmmss'

# --------------------------------------------------------------------- input
if (-not (Test-Path $MapFile))   { throw "Missing $MapFile - run this script from inside the repo folder." }
if (-not (Test-Path $AhkSource)) { throw "Missing $AhkSource - run this script from inside the repo folder." }

$bindings = @((Get-Content $MapFile -Raw | ConvertFrom-Json).bindings)
if ($bindings.Count -eq 0) { throw "No bindings found in $MapFile." }

$installedYears = @(Get-InstalledSolidWorksYears)
$year      = Get-SolidWorksYear -Requested $Version
$SWRoot    = "HKCU:\Software\SolidWorks\SOLIDWORKS $year"
$Customize = "$SWRoot\Customization"

# ------------------------------------------------------------------- mapping
function Get-AcceleratorEntries {
    # One entry per registry value key we are going to write.
    #   AddArray     = the shortcut to add
    #   SubArray     = the SolidWorks default bound to the same key, suppressed
    param([string] $SolidWorksYear, $Bindings)

    $base = "HKCU:\Software\SolidWorks\SOLIDWORKS $SolidWorksYear\Customization"
    $list = New-Object System.Collections.Generic.List[object]

    foreach ($b in $Bindings) {
        $vk    = [int][char]$b.key
        $fVirt = 3 + $(if ($b.shift) { 4 } else { 0 })     # FVIRTKEY | FNOINVERT [| FSHIFT]
        $sub   = "${fVirt}_${vk}"

        # tPlate0/1/2 = the shortcut plates SolidWorks keeps per UI context.
        foreach ($plate in 0, 1, 2) {
            $root = "$base\tPlate$plate\Custom Accelerators"

            $list.Add([pscustomobject]@{
                Path  = "$root\AddArray\$sub"
                FVirt = $fVirt
                Key   = $vk
                Cmd   = [int]$b.command
            })

            if ($b.replacesCommand) {
                $list.Add([pscustomobject]@{
                    Path  = "$root\SubArray\$sub"
                    FVirt = $fVirt
                    Key   = $vk
                    Cmd   = [int]$b.replacesCommand
                })
            }
        }
    }
    return $list
}

function Format-AccelValue {
    param([int] $FVirt, [int] $Key, [int] $Cmd)
    @(
        ('"fVirt"=dword:{0:x8}' -f $FVirt)
        ('"key"=dword:{0:x8}'   -f $Key)
        ('"cmd"=dword:{0:x8}'   -f $Cmd)
    )
}

function ConvertTo-RegText {
    # Renders accelerator entries as a .reg body (Windows Registry Editor 5.00).
    param($Entries)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Windows Registry Editor Version 5.00')
    $lines.Add('')
    foreach ($e in $Entries) {
        $lines.Add("[$($e.Path -replace '^HKCU:', 'HKEY_CURRENT_USER')]")
        foreach ($l in (Format-AccelValue $e.FVirt $e.Key $e.Cmd)) { $lines.Add($l) }
        $lines.Add('')
    }
    return $lines
}

function ConvertTo-RevertRegText {
    # For every key we are about to touch: restore its current values if it
    # already holds someone else's shortcut, otherwise delete the key. An entry
    # that already holds exactly what we are writing is ours (from an earlier
    # install whose backup is gone), so undoing it means deleting it too.
    param($Entries)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Windows Registry Editor Version 5.00')
    $lines.Add('')

    foreach ($e in $Entries) {
        $regPath = $e.Path -replace '^HKCU:', 'HKEY_CURRENT_USER'
        $current = $null
        if (Test-Path $e.Path) {
            try { $current = Get-ItemProperty -Path $e.Path -ErrorAction Stop } catch { $current = $null }
        }

        $hasValues = $current -and $null -ne $current.fVirt -and $null -ne $current.key -and $null -ne $current.cmd
        $alreadyOurs = $hasValues -and
            ([int]$current.fVirt -eq $e.FVirt) -and
            ([int]$current.key   -eq $e.Key)   -and
            ([int]$current.cmd   -eq $e.Cmd)

        if (-not $hasValues -or $alreadyOurs) {
            $lines.Add("[-$regPath]")
        }
        else {
            $lines.Add("[$regPath]")
            foreach ($l in (Format-AccelValue ([int]$current.fVirt) ([int]$current.key) ([int]$current.cmd))) { $lines.Add($l) }
        }
        $lines.Add('')
    }
    return $lines
}

function Write-RegFile {
    param([string] $Path, $Lines)
    # .reg files must be UTF-16LE with CRLF for reg.exe / regedit to read them.
    $text = ($Lines -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.Encoding]::Unicode)
}

function Write-BindingList {
    param($Bindings, [string] $Color, [switch] $ShowCommand)
    foreach ($b in $Bindings) {
        $label = $(if ($b.shift) { "Shift+$($b.key)" } else { "$($b.key)" })
        if ($ShowCommand) { Say ("  {0,-8} -> {1,-22} cmd={2}" -f $label, $b.action, $b.command) $Color }
        else              { Say ("  {0,-8} -> {1}" -f $label, $b.action) $Color }
    }
}

function Find-AutoHotkey {
    $candidates = @()
    if ($env:LOCALAPPDATA)        { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe') }
    if ($env:ProgramFiles)        { $candidates += (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe') }
    if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'AutoHotkey\v2\AutoHotkey64.exe') }
    foreach ($p in $candidates) { if ($p -and (Test-Path $p)) { return (Resolve-Path $p).Path } }
    $cmd = Get-Command 'AutoHotkey64.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Stop-ControlsProcesses {
    # Any copy already running - ours, an older one elsewhere, or one started
    # by hand - would be a second mouse hook on right-drag. Exactly one runs.
    try {
        Get-CimInstance Win32_Process -Filter "Name='AutoHotkey64.exe'" -ErrorAction Stop |
            Where-Object { $_.CommandLine -and $_.CommandLine -like '*SolidWorksOnshapeControls.ahk*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch {
        # CIM can be unavailable; #SingleInstance Force still stops two copies
        # of the same file from coexisting.
    }
}

$entries = Get-AcceleratorEntries -SolidWorksYear $year -Bindings $bindings

Say ''
Say '  Onshape Controls for SolidWorks' Cyan
Say '  --------------------------------' DarkGray
Say ("  SolidWorks {0}   {1} bindings   {2} registry keys" -f $year, $bindings.Count, $entries.Count)
Say ("  Repo:      {0}" -f $RepoRoot)
if ($installedYears.Count -gt 1 -and -not $Version) {
    Say ("  Installed: {0}. Using {1}; pass -Version <year> to target another." -f ($installedYears -join ', '), $year) Yellow
}
if ($DryRun) { Say '  DRY RUN - nothing will be written' Yellow }

# --------------------------------------------------------------- export only
if ($ExportReg) {
    $out = Join-Path $BuildDir "onshape-keybinds-$year.reg"
    if ($DryRun) {
        Say ''
        Say "  dry run: would write $out" Yellow
        return
    }
    Step "Exporting .reg for SolidWorks $year"
    if (-not (Test-Path $BuildDir)) { New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null }
    Write-RegFile -Path $out -Lines (ConvertTo-RegText -Entries $entries)
    Say "  wrote $out" Green
    Say '  Import with: right-click the file > Merge (close SolidWorks first).' Yellow
    return
}

# ---------------------------------------------------------------- preflight
if ((Get-Process SLDWORKS -ErrorAction SilentlyContinue) -and -not $Force) {
    Say ''
    Say '  SolidWorks is running. Close it and run this again.' Red
    Say '  SolidWorks rewrites its shortcut table when it exits, so anything' Red
    Say '  installed while it is open gets thrown away.' Red
    Say '  (Override with -Force if you know what you are doing.)' DarkGray
    exit 1
}

if (-not $DryRun -and -not (Test-Path $BackupDir)) {
    New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
}

# --------------------------------------------------------- 1. keyboard layer
if (-not $NoKeybinds) {
    Step "Keyboard layer - native SolidWorks shortcuts ($year)"

    if ($DryRun) {
        Write-BindingList -Bindings $bindings -Color DarkGray -ShowCommand
        Say ("  would write {0} keys under {1}" -f $entries.Count, $Customize) DarkYellow
    }
    else {
        # Full snapshot, in case anything ever needs a manual rescue.
        if (Test-Path $Customize) {
            $snapshot = Join-Path $BackupDir "Customization-v$year-$Stamp.reg"
            $rc = Invoke-Reg -Arguments @('export', ($Customize -replace '^HKCU:', 'HKEY_CURRENT_USER'), $snapshot, '/y')
            if ($rc -eq 0) { Say "  backed up current shortcuts -> $(Split-Path $snapshot -Leaf)" DarkGray }
            else { Say '  could not export your existing shortcuts (continuing; revert point still written)' Yellow }
        }

        # Surgical revert point. The FIRST one for a given SolidWorks year is
        # the one that matters: it describes the machine before this tool was
        # ever installed, so later installs reuse it instead of overwriting it
        # with our own layout (which would make uninstall a no-op).
        $existing = @(Get-RevertPoints -BackupDir $BackupDir -Year $year)
        $revert = if ($existing.Count -gt 0) { $existing[0].FullName } else { $null }
        if ($revert) {
            Say "  keeping original revert point -> $(Split-Path $revert -Leaf)" DarkGray
        }
        else {
            $revert = Join-Path $BackupDir "customaccel-v$year-$Stamp.reg"
            Write-RegFile -Path $revert -Lines (ConvertTo-RevertRegText -Entries $entries)
            Say "  wrote revert point -> $(Split-Path $revert -Leaf)" DarkGray
        }

        foreach ($e in $entries) {
            if (-not (Test-Path $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
            New-ItemProperty -Path $e.Path -Name 'fVirt' -Value $e.FVirt -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $e.Path -Name 'key'   -Value $e.Key   -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $e.Path -Name 'cmd'   -Value $e.Cmd   -PropertyType DWord -Force | Out-Null
        }

        Write-BindingList -Bindings $bindings -Color Green

        # Verify from the registry, not from what we think we wrote.
        $addRoot = "$Customize\tPlate0\Custom Accelerators\AddArray"
        $written = @(Get-ChildItem $addRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d+_\d+$' }).Count
        if ($written -ge $bindings.Count) { Say "  verified: $written shortcuts present" Green }
        else { Say "  WARNING: only $written of $($bindings.Count) shortcuts found in the registry" Yellow }
    }

    # SolidWorks Simplified Interface has been seen to swallow custom accelerators.
    $simple = $null
    try { $simple = (Get-ItemProperty "$SWRoot\General" -Name 'Use Simplified Interface' -ErrorAction Stop).'Use Simplified Interface' } catch { $simple = $null }
    if ($simple -eq 1) {
        Say ''
        Say '  NOTE: SolidWorks is set to use the Simplified Interface, which can stop' Yellow
        Say '  custom shortcuts from firing. Turn it off (Tools > Options > System' Yellow
        Say '  Options > General) or run:' Yellow
        Say "    Set-ItemProperty 'HKCU:\Software\SolidWorks\SOLIDWORKS $year\General' -Name 'Use Simplified Interface' -Value 0" DarkGray
    }
}

# ------------------------------------------------------------ 2. mouse layer
Step 'Mouse layer - AutoHotkey v2'

$ahkExe          = Find-AutoHotkey
$installedScript = Join-Path $InstallDir 'SolidWorksOnshapeControls.ahk'
$startupShortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'SolidWorks Onshape Controls.lnk'

if (-not $ahkExe) {
    Say '  AutoHotkey v2 was not found.' Yellow
    Say '  Install it from https://www.autohotkey.com (the v2 installer, default options),' Yellow
    Say '  then run this script again to get right-drag rotate / middle-drag pan.' Yellow
    Say '  The keyboard shortcuts above do not need AutoHotkey.' DarkGray
}
elseif ($DryRun) {
    Say "  would copy the mouse script to $installedScript" DarkGray
    Say "  would start it with $ahkExe" DarkGray
    if (-not $NoAutostart) { Say '  would add a Startup shortcut' DarkGray }
}
else {
    # Exactly one copy may run, and exactly one may autostart.
    Stop-ControlsProcesses
    if (-not $NoAutostart) {
        foreach ($dupe in @(Remove-ScriptStartupShortcuts -KeepName (Split-Path $startupShortcut -Leaf) -BackupDir $BackupDir)) {
            Say "  set aside an older startup shortcut -> $dupe" Yellow
        }
    }

    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    Copy-Item -LiteralPath $AhkSource -Destination $installedScript -Force
    Say "  installed -> $installedScript" Green

    if (-not $NoAutostart) {
        $shell = New-Object -ComObject WScript.Shell
        $sc = $shell.CreateShortcut($startupShortcut)
        $sc.TargetPath       = $ahkExe
        $sc.Arguments        = '"' + $installedScript + '"'
        $sc.WorkingDirectory = $InstallDir
        $sc.Description      = 'Onshape-style mouse and pan controls for SolidWorks'
        $sc.Save()
        Say "  startup shortcut -> $startupShortcut" Green
    }

    Start-Process -FilePath $ahkExe -ArgumentList ('"' + $installedScript + '"')
    Say '  started' Green
}

# ------------------------------------------------------------------- summary
Step 'Done'
if ($DryRun) {
    Say '  Dry run only - nothing was written and nothing was started.' Yellow
    Say '  Re-run without -DryRun to apply.' Yellow
    return
}

if (-not $NoKeybinds) { Say "  Keyboard: SolidWorks $year now has the Onshape key layout." Green }
if ($ahkExe)          { Say '  Mouse:    right-drag rotates, middle-drag pans (look for the green H in the tray).' Green }
else                  { Say '  Mouse:    skipped - AutoHotkey v2 is not installed.' Yellow }

Say ''
if (-not $NoKeybinds) { Say '  Next: start SolidWorks and open a part. C = Circle, Shift+E = Extrude,' DarkGray }
if ($ahkExe)          { Say '  right-drag = rotate, middle-drag = pan.' DarkGray }
if (-not $NoKeybinds) { Say '  Undo everything later with .\Uninstall.ps1' DarkGray }
Say ("  Backups: {0}" -f $BackupDir) DarkGray
