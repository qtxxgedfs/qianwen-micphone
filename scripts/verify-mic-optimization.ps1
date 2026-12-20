<#
.SYNOPSIS
    Read-only verification for the Realtek microphone idle and effects fix.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\MicFxInterop.cs'

Write-Output '=== System ==='
'Boot time: ' + (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
'Time now : ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

Write-Output ''
Write-Output '=== Audio driver and component versions ==='
Get-CimInstance Win32_PnPSignedDriver |
    Where-Object {
        $_.DeviceName -match '^Realtek High Definition Audio$|^Realtek Audio Effects Component$|^Fortemedia|^AMD Audio CoProcessor$'
    } |
    Select-Object DeviceName, DriverVersion, DriverDate, InfName, IsSigned |
    Sort-Object DeviceName |
    Format-Table -AutoSize

Write-Output '=== Realtek PowerSettings ==='
$classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e96c-e325-11ce-bfc1-08002be10318}'
$realtekInstances = @()
foreach ($dir in Get-ChildItem -LiteralPath $classRoot -ErrorAction SilentlyContinue) {
    if ($dir.PSChildName -notmatch '^\d{4}$') { continue }
    $props = Get-ItemProperty -LiteralPath $dir.PSPath -ErrorAction SilentlyContinue
    if ($props.DriverDesc -ne 'Realtek High Definition Audio') { continue }
    $powerKey = Join-Path $dir.PSPath 'PowerSettings'
    if (-not (Test-Path -LiteralPath $powerKey)) { continue }
    $realtekInstances += [pscustomobject]@{ Instance = $dir.PSChildName; Properties = $props; PowerKey = $powerKey }
}
if (-not $realtekInstances.Count) {
    Write-Output 'No Realtek High Definition Audio PowerSettings instance found.'
}
foreach ($item in $realtekInstances) {
    Write-Output ('Instance ' + $item.Instance + ' | version ' + $item.Properties.DriverVersion + ' | ' + $item.Properties.InfPath)
    $values = Get-ItemProperty -LiteralPath $item.PowerKey
    foreach ($name in 'ConservationIdleTime','PerformanceIdleTime','IdlePowerState') {
        $bytes = [byte[]]$values.$name
        $uint = [BitConverter]::ToUInt32($bytes,0)
        '{0} = {1} (uint32={2})' -f $name,(($bytes | ForEach-Object { $_.ToString('x2') }) -join ' '),$uint
    }
    Write-Output 'Expected for the final tested fix: both IdleTime values = ff ff ff ff (Extended) or 00 00 00 00 (Disabled); IdlePowerState=03 00 00 00.'
}

Write-Output ''
Write-Output '=== Default capture endpoint: Disable_SysFx (Core Audio) ==='
if (Test-Path -LiteralPath $lib) {
    try {
        Add-Type -Path $lib
        'Disable_SysFx: ' + [MicFxInterop]::GetDisableSysFx()
        'Expected after the fix: present, value=1'
    } catch {
        'Unable to read the default capture endpoint: ' + $_.Exception.Message
    }
} else {
    'Helper not found: ' + $lib
}

Write-Output ''
Write-Output '=== Active Realtek audio device power state ==='
$realtekDevice = Get-PnpDevice -Class MEDIA -ErrorAction SilentlyContinue |
    Where-Object { $_.FriendlyName -match '^Realtek.*Audio' -and $_.InstanceId -match '^HDAUDIO' } |
    Select-Object -First 1
if ($realtekDevice) {
    try {
        $powerData = [byte[]](Get-PnpDeviceProperty -InstanceId $realtekDevice.InstanceId -KeyName 'DEVPKEY_Device_PowerData' -ErrorAction Stop).Data
        $state = [BitConverter]::ToInt32($powerData,4)
        $label = switch ($state) { 1 { 'D0 (active)' } 4 { 'D3 (low power)' } default { 'unknown' } }
        'Device: ' + $realtekDevice.FriendlyName
        'State : ' + $state + ' - ' + $label
        'If the device has been idle for >10 seconds, D0 is the expected state after the fix.'
    } catch {
        'Unable to read Realtek power state: ' + $_.Exception.Message
    }
} else {
    'Active Realtek HD Audio device not found.'
}

Write-Output ''
Write-Output '=== Pending reboot flags ==='
'Windows Update RebootRequired = ' + [bool](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' -ErrorAction SilentlyContinue)
'PendingFileRenameOperations    = ' + [bool](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue).PendingFileRenameOperations
