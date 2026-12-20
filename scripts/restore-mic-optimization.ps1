<#
.SYNOPSIS
    Reverts the Realtek idle timeout and re-enables microphone system effects.

.DESCRIPTION
    Restores both Realtek idle timers to IdleTimeoutSeconds (default 10, the
    value observed before the fix). Re-enables system
    audio effects on the default capture endpoint. Run from an elevated
    PowerShell because the idle timeout is under HKLM.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 86400)]
    [int]$IdleTimeoutSeconds = 10,
    [string]$ClassInstance
)

$ErrorActionPreference = 'Stop'
$isAdmin = ([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script from an elevated PowerShell session.' }

$classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e96c-e325-11ce-bfc1-08002be10318}'
$candidates = @()
foreach ($dir in Get-ChildItem -LiteralPath $classRoot) {
    if ($dir.PSChildName -notmatch '^\d{4}$') { continue }
    $props = Get-ItemProperty -LiteralPath $dir.PSPath -ErrorAction SilentlyContinue
    if ($props.DriverDesc -ne 'Realtek High Definition Audio') { continue }
    $powerKey = Join-Path $dir.PSPath 'PowerSettings'
    if (Test-Path -LiteralPath $powerKey) {
        $candidates += [pscustomobject]@{ Instance = $dir.PSChildName; PowerKey = $powerKey }
    }
}
if ($ClassInstance) { $selected = @($candidates | Where-Object { $_.Instance -eq $ClassInstance }) } else { $selected = $candidates }
if ($selected.Count -ne 1) {
    $found = if ($candidates.Count) { ($candidates | ForEach-Object { $_.Instance }) -join ', ' } else { '(none)' }
    throw "Expected exactly one Realtek PowerSettings instance. Found: $found. Use -ClassInstance to select one."
}

$powerKey = $selected[0].PowerKey
$bytes = [BitConverter]::GetBytes([uint32]$IdleTimeoutSeconds)
Set-ItemProperty -LiteralPath $powerKey -Name 'ConservationIdleTime' -Value $bytes -Type Binary
Set-ItemProperty -LiteralPath $powerKey -Name 'PerformanceIdleTime' -Value $bytes -Type Binary
Write-Output ("Restored both Realtek idle timeouts to {0} seconds." -f $IdleTimeoutSeconds)

$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\MicFxInterop.cs'
Add-Type -Path $lib
'Re-enabling system audio effects. Readback: ' + [MicFxInterop]::SetDisableSysFx([uint32]0)
Write-Output 'Rollback complete. Reload the audio device or reboot for all changes to take effect.'
