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
