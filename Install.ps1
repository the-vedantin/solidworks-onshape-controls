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
    closed while this runs. Everything touched is backed up to .\backup first
    and Uninstall.ps1 replays that backup.

    No administrator rights are needed and nothing is installed system-wide.

.PARAMETER Version
    SolidWorks year to target (2024, 2025, 2026, ...). Default: newest found.

.PARAMETER DryRun
    Print every registry path and value that would be written. Changes nothing.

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

$RepoRoot   = $PSScriptRoot
$MapFile    = Join-Path $RepoRoot 'keybinds\onshape-keybinds.json'
$AhkSource  = Join-Path $RepoRoot 'ahk\SolidWorksOnshapeControls.ahk'
$BackupDir  = Join-Path $RepoRoot 'backup'
$BuildDir   = Join-Path $RepoRoot 'build'
$InstallDir = Join-Path $env:LOCALAPPDATA 'SW-Onshape-Controls'
$Stamp      = Get-Date -Format 'yyyyMMdd-HHmmss'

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

# --------------------------------------------------------------------- input
if (-not (Test-Path $MapFile))   { throw "Missing $MapFile - run this script from inside the repo folder." }
if (-not (Test-Path $AhkSource)) { throw "Missing $AhkSource - run this script from inside the repo folder." }

$bindings = @((Get-Content $MapFile -Raw | ConvertFrom-Json).bindings)
if ($bindings.Count -eq 0) { throw "No bindings found in $MapFile." }

# ------------------------------------------------------------- version detect
function Get-SolidWorksYear {
    param([string] $Requested)

    if ($Requested) {
        $clean = $Requested.Trim() -replace '(?i)^solidworks\s*', ''
        if ($clean -notmatch '^\d{4}$') { throw "-Version expects a year such as 2025 (got '$Requested')." }
        return $clean
    }

    $years = @()
    $root = 'HKCU:\Software\SolidWorks'
    if (Test-Path $root) {
        $years = @(Get-ChildItem $root -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.PSChildName -match '^SOLIDWORKS\s+(\d{4})$') { [int]$Matches[1] }
        })
    }

    if (-not $years) {
        # SolidWorks has never been launched for this user: ask the uninstall list.
        $years = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.GetValue('DisplayName') } |
            Where-Object { $_ -match '(?i)SOLIDWORKS\s+(\d{4})' } |
            ForEach-Object { [int]([regex]::Match($_, '(\d{4})').Groups[1].Value) })
    }

    $years = @($years | Sort-Object -Unique)
    if (-not $years) {
        throw "Could not find an installed SolidWorks. Start SolidWorks once, then run this again, or pass -Version 2025."
    }

    $newest = ($years | Measure-Object -Maximum).Maximum
    if ($years.Count -gt 1) {
        Say ("SolidWorks found: {0}. Using {1}; pass -Version <year> to target another." -f ($years -join ', '), $newest) Yellow
    }
    return "$newest"
}

$year      = Get-SolidWorksYear -Requested $Version
$SWRoot    = "HKCU:\Software\SolidWorks\SOLIDWORKS $year"
$Customize = "$SWRoot\Customization"

# ------------------------------------------------------------------- mapping
function Get-AcceleratorEntries {
    param([string] $SolidWorksYear)

    $base = "HKCU:\Software\SolidWorks\SOLIDWORKS $SolidWorksYear\Customization"
    $list = New-Object System.Collections.Generic.List[object]

    foreach ($b in $bindings) {
        $vk    = [int][char]$b.key
        $fVirt = 3 + $(if ($b.shift) { 4 } else { 0 })     # FVIRTKEY | FNOINVERT [| FSHIFT]
        $sub   = "${fVirt}_${vk}"
        $label = $(if ($b.shift) { "Shift+$($b.key)" } else { "$($b.key)" })

        # tPlate0/1/2 = the shortcut plates SolidWorks keeps per UI context.
        foreach ($plate in 0, 1, 2) {
            $root = "$base\tPlate$plate\Custom Accelerators"

            $list.Add([pscustomobject]@{
                Path   = "$root\AddArray\$sub"
                FVirt  = $fVirt
                Key    = $vk
                Cmd    = [int]$b.command
                Label  = $label
                Action = $b.action
                Kind   = 'add'
            })

            if ($b.replacesCommand) {
                $list.Add([pscustomobject]@{
                    Path   = "$root\SubArray\$sub"
                    FVirt  = $fVirt
                    Key    = $vk
                    Cmd    = [int]$b.replacesCommand
                    Label  = $label
                    Action = "suppress default: $($b.replacesAction)"
                    Kind   = 'suppress'
                })
            }
        }
    }
    return $list
}

function ConvertTo-RegText {
    # Renders accelerator entries as a .reg file body (Windows Registry Editor 5.00).
    param($Entries)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Windows Registry Editor Version 5.00')
    $lines.Add('')
    foreach ($e in $Entries) {
        $lines.Add("[$($e.Path -replace '^HKCU:', 'HKEY_CURRENT_USER')]")
        $lines.Add(('"fVirt"=dword:{0:x8}' -f $e.FVirt))
        $lines.Add(('"key"=dword:{0:x8}'   -f $e.Key))
        $lines.Add(('"cmd"=dword:{0:x8}'   -f $e.Cmd))
        $lines.Add('')
    }
    return $lines
}

function ConvertTo-RevertRegText {
    # For every key we are about to touch: restore its current values if it
    # already existed, otherwise delete it. Replaying this file puts the
    # machine back exactly as it was.
    param($Entries)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('Windows Registry Editor Version 5.00')
    $lines.Add('')
    $seen  = @{}

    foreach ($e in $Entries) {
        if ($seen.ContainsKey($e.Path)) { continue }
        $seen[$e.Path] = $true
        $regPath = $e.Path -replace '^HKCU:', 'HKEY_CURRENT_USER'

        $existing = $null
        if (Test-Path $e.Path) {
            try { $existing = Get-ItemProperty -Path $e.Path -ErrorAction Stop } catch { $existing = $null }
        }

        if ($existing -and $null -ne $existing.fVirt -and $null -ne $existing.key -and $null -ne $existing.cmd) {
            $lines.Add("[$regPath]")
            $lines.Add(('"fVirt"=dword:{0:x8}' -f [int]$existing.fVirt))
            $lines.Add(('"key"=dword:{0:x8}'   -f [int]$existing.key))
            $lines.Add(('"cmd"=dword:{0:x8}'   -f [int]$existing.cmd))
        } else {
            $lines.Add("[-$regPath]")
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

$entries = Get-AcceleratorEntries -SolidWorksYear $year

Say ''
Say '  Onshape Controls for SolidWorks' Cyan
Say '  --------------------------------' DarkGray
Say ("  SolidWorks {0}   {1} bindings   {2} registry keys" -f $year, $bindings.Count, $entries.Count)
Say ("  Repo:      {0}" -f $RepoRoot)
if ($DryRun) { Say '  DRY RUN - nothing will be written' Yellow }

# --------------------------------------------------------------- export only
if ($ExportReg) {
    Step "Exporting .reg for SolidWorks $year"
    if (-not (Test-Path $BuildDir)) { New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null }
    $out = Join-Path $BuildDir "onshape-keybinds-$year.reg"
    Write-RegFile -Path $out -Lines (ConvertTo-RegText -Entries $entries)
    Say "  wrote $out" Green
    Say '  Import with: right-click the file > Merge (close SolidWorks first).' Yellow
    return
}

# ---------------------------------------------------------------- preflight
$sw = Get-Process SLDWORKS -ErrorAction SilentlyContinue
if ($sw -and -not $Force) {
    Say ''
    Say '  SolidWorks is running. Close it and run this again.' Red
    Say '  SolidWorks rewrites its shortcut table when it exits, so anything' Red
    Say '  installed while it is open gets thrown away.' Red
    Say '  (Override with -Force if you know what you are doing.)' DarkGray
    exit 1
}

if (-not $DryRun) {
    if (-not (Test-Path $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
}

# --------------------------------------------------------- 1. keyboard layer
if (-not $NoKeybinds) {
    Step "Keyboard layer - native SolidWorks shortcuts ($year)"

    if ($DryRun) {
        foreach ($b in $bindings) {
            $label = $(if ($b.shift) { "Shift+$($b.key)" } else { "$($b.key)" })
            Say ("  {0,-8} -> {1,-22} cmd={2}" -f $label, $b.action, $b.command) DarkGray
        }
        Say ("  would write {0} keys under {1}" -f $entries.Count, $Customize) DarkYellow
    }
    else {
        # Full snapshot, in case anything ever needs a manual rescue.
        $snapshot = Join-Path $BackupDir "Customization-v$year-$Stamp.reg"
        if (Test-Path $Customize) {
            $rc = Invoke-Reg -Arguments @('export', ($Customize -replace '^HKCU:', 'HKEY_CURRENT_USER'), $snapshot, '/y')
            if ($rc -eq 0) { Say "  backed up current shortcuts -> $(Split-Path $snapshot -Leaf)" DarkGray }
            else { Say '  could not export your existing shortcuts (continuing; revert point still written)' Yellow }
        }

        # Surgical revert file: restores or deletes exactly the keys below.
        $revert = Join-Path $BackupDir "customaccel-v$year-$Stamp.reg"
        Write-RegFile -Path $revert -Lines (ConvertTo-RevertRegText -Entries $entries)
        Say "  wrote revert point -> $(Split-Path $revert -Leaf)" DarkGray

        foreach ($e in $entries) {
            if (-not (Test-Path $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
            New-ItemProperty -Path $e.Path -Name 'fVirt' -Value $e.FVirt -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $e.Path -Name 'key'   -Value $e.Key   -PropertyType DWord -Force | Out-Null
            New-ItemProperty -Path $e.Path -Name 'cmd'   -Value $e.Cmd   -PropertyType DWord -Force | Out-Null
        }

        foreach ($b in $bindings) {
            $label = $(if ($b.shift) { "Shift+$($b.key)" } else { "$($b.key)" })
            Say ("  {0,-8} -> {1}" -f $label, $b.action) Green
        }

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

function Find-AutoHotkey {
    $candidates = @()
    if ($env:LOCALAPPDATA)   { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe') }
    if ($env:ProgramFiles)   { $candidates += (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe') }
    if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'AutoHotkey\v2\AutoHotkey64.exe') }
    foreach ($p in $candidates) { if ($p -and (Test-Path $p)) { return (Resolve-Path $p).Path } }
    $cmd = Get-Command 'AutoHotkey64.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$ahkExe = Find-AutoHotkey
$installedScript = Join-Path $InstallDir 'SolidWorksOnshapeControls.ahk'

function Stop-InstalledControls {
    param([string] $ScriptPath)
    try {
        Get-CimInstance Win32_Process -Filter "Name='AutoHotkey64.exe'" -ErrorAction Stop |
            Where-Object { $_.CommandLine -and $_.CommandLine -like "*$ScriptPath*" } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    } catch {
        # CIM can be unavailable; a stale instance is harmless because
        # #SingleInstance Force makes the new copy replace it.
    }
}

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
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    Copy-Item -LiteralPath $AhkSource -Destination $installedScript -Force
    Say "  installed -> $installedScript" Green

    Stop-InstalledControls -ScriptPath $installedScript
    Start-Sleep -Milliseconds 400

    if (-not $NoAutostart) {
        $startupDir = [Environment]::GetFolderPath('Startup')
        $lnk = Join-Path $startupDir 'SolidWorks Onshape Controls.lnk'
        $shell = New-Object -ComObject WScript.Shell
        $sc = $shell.CreateShortcut($lnk)
        $sc.TargetPath       = $ahkExe
        $sc.Arguments        = '"' + $installedScript + '"'
        $sc.WorkingDirectory = $InstallDir
        $sc.Description      = 'Onshape-style mouse and pan controls for SolidWorks'
        $sc.Save()
        Say "  startup shortcut -> $lnk" Green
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
if ($ahkExe) { Say '  Mouse:    right-drag rotates, middle-drag pans (look for the green H in the tray).' Green }
if (-not $ahkExe) { Say '  Mouse:    skipped - AutoHotkey v2 is not installed.' Yellow }
Say ''
Say "  Next: start SolidWorks and open a part. Press C for Circle, Shift+E to extrude," DarkGray
Say "  right-drag to rotate. Undo everything later with .\Uninstall.ps1" DarkGray
Say ("  Backups: {0}" -f $BackupDir) DarkGray
