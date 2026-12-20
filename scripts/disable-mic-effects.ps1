<#
.SYNOPSIS
    Disables (or re-enables) system audio effects on the default capture endpoint.

.DESCRIPTION
    Uses the Core Audio IPropertyStore to set PKEY_AudioEndpoint_Disable_SysFx.
    Use -Enable to restore effects. This modifies only the current default
    microphone endpoint, not speakers or other capture devices.
#>
[CmdletBinding()]
param(
    [switch]$Enable
)

$ErrorActionPreference = 'Stop'
$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\MicFxInterop.cs'
if (-not (Test-Path -LiteralPath $lib)) { throw "Helper file not found: $lib" }
Add-Type -Path $lib

$before = [MicFxInterop]::GetDisableSysFx()
Write-Output ("Current default capture Disable_SysFx: " + $before)
if ($before -eq 'not set (defaults to enabled)') {
    Write-Output 'Note: when the property is absent, Windows enables system effects by default.'
}

$target = if ($Enable) { [uint32]0 } else { [uint32]1 }
$readback = [MicFxInterop]::SetDisableSysFx($target)
Write-Output ("Readback after change: " + $readback)
$success = if ($Enable) { $readback -eq 'present, value=0' } else { $readback -eq 'present, value=1' }
if (-not $success) { throw 'Readback did not match the requested value.' }

if (-not $Enable) {
    Write-Output 'System audio effects are now disabled for the default capture endpoint.'
} else {
    Write-Output 'System audio effects are now re-enabled for the default capture endpoint.'
}
