# Shared helpers for Install.ps1 and Uninstall.ps1. Dot-sourced, never run directly.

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

function Get-InstalledSolidWorksYears {
    # SolidWorks keeps one HKCU\Software\SolidWorks\SOLIDWORKS <year> key per
    # installed release, so this is the reliable list. If it has never been
    # launched for this user, fall back to the uninstall registry.
    $years = @()
    if (Test-Path 'HKCU:\Software\SolidWorks') {
        $years = @(Get-ChildItem 'HKCU:\Software\SolidWorks' -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.PSChildName -match '^SOLIDWORKS\s+(\d{4})$') { [int]$Matches[1] }
        })
    }

    if (-not $years) {
        $years = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.GetValue('DisplayName') } |
            Where-Object { $_ -match '(?i)SOLIDWORKS\s+(\d{4})' } |
            ForEach-Object { [int]([regex]::Match($_, '(\d{4})').Groups[1].Value) })
    }

    return @($years | Sort-Object -Unique)
}

function Get-SolidWorksYear {
    param([string] $Requested)

    if ($Requested) {
        $clean = $Requested.Trim() -replace '(?i)^solidworks\s*', ''
        if ($clean -notmatch '^\d{4}$') { throw "-Version expects a year such as 2025 (got '$Requested')." }
        return $clean
    }

    $years = @(Get-InstalledSolidWorksYears)
    if (-not $years) {
        throw 'Could not find an installed SolidWorks. Start SolidWorks once, then run this again, or pass -Version 2025.'
    }
    return "$(($years | Measure-Object -Maximum).Maximum)"
}

# Revert points are named by the one pattern both scripts must agree on.
$RevertFilePattern = 'customaccel-v*.reg'

# The Startup shortcut the installer owns. Uninstall removes exactly this one
# and nothing else, so a copy the user set up themselves is never destroyed.
$ManagedShortcutName = 'SolidWorks Onshape Controls.lnk'

function Get-RevertPoints {
    # Oldest first. The FIRST revert point written for a SolidWorks year
    # describes the machine before this tool was ever installed, so install
    # reuses it; a later one would describe our own layout and turn uninstall
    # into a no-op.
    param([string] $BackupDir, [string] $Year)

    if (-not (Test-Path $BackupDir)) { return @() }
    $filter = if ($Year) { "customaccel-v$Year-*.reg" } else { $RevertFilePattern }
    return @(Get-ChildItem $BackupDir -Filter $filter -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
}

function Remove-ScriptStartupShortcuts {
    # Any Startup shortcut launching a copy of SolidWorksOnshapeControls.ahk
    # puts a SECOND mouse hook on right-drag alongside ours. -KeepName spares
    # the one the installer is about to create, but every other one is copied
    # into -BackupDir first so Uninstall can put the user's own entry back.
    # Returns the names removed.
    param([string] $KeepName, [string] $BackupDir)

    $removed = @()
    $startupDir = [Environment]::GetFolderPath('Startup')
    $shell = New-Object -ComObject WScript.Shell
    foreach ($file in @(Get-ChildItem $startupDir -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
        if ($KeepName -and $file.Name -eq $KeepName) { continue }
        try { $sc = $shell.CreateShortcut($file.FullName) } catch { continue }
        $launch = "$($sc.TargetPath) $($sc.Arguments)"
        if ($launch -notlike '*SolidWorksOnshapeControls.ahk*') { continue }

        if ($BackupDir) {
            $keep = Join-Path (Join-Path $BackupDir 'startup') $file.Name
            if (-not (Test-Path $keep)) {
                New-Item -ItemType Directory -Path (Split-Path $keep) -Force | Out-Null
                Copy-Item -LiteralPath $file.FullName -Destination $keep -Force
            }
        }

        Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
        $removed += $file.Name
    }
    return $removed
}

function Restore-ScriptStartupShortcuts {
    # Gives back the Startup shortcuts the installer moved aside, so a machine
    # that had its own entry ends up exactly as it started.
    param([string] $BackupDir)

    $saved = Join-Path $BackupDir 'startup'
    if (-not (Test-Path $saved)) { return @() }

    $restored = @()
    $startupDir = [Environment]::GetFolderPath('Startup')
    foreach ($file in @(Get-ChildItem $saved -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
        $dest = Join-Path $startupDir $file.Name
        if (Test-Path $dest) { continue }
        Copy-Item -LiteralPath $file.FullName -Destination $dest -Force
        $restored += $file.Name
    }
    return $restored
}
