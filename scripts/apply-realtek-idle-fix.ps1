<#
.SYNOPSIS
    Changes the Realtek audio idle timeouts and writes a backup first.

.DESCRIPTION
    Default (Extended) writes FF FF FF FF to both idle timers. On the tested
    Realtek driver, zero was rewritten to 10 seconds at boot while FF FF FF FF
    survived a real reboot.

    Use -Mode Disabled to write the Microsoft-documented 00 00 00 00 value.
    Use -Mode Extended if that value is reset on your machine.

    Must be run from an elevated Windows PowerShell session.
#>
[CmdletBinding()]
param(
    [ValidateSet('Extended', 'Disabled')]
    [string]$Mode = 'Extended',
    [string]$ClassInstance,
    [string]$BackupRoot
)

$ErrorActionPreference = 'Stop'
$isAdmin = ([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'Run this script from an elevated PowerShell session.'
}

if (-not $BackupRoot) {
    $BackupRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'backups'
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot ('realtek-idle-' + $stamp)
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
$logPath = Join-Path $backupDir 'apply.log'

function Write-Log {
    param([string]$Message)
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss.fff'), $Message
    $line | Tee-Object -FilePath $logPath -Append
}

function Read-HexBytes {
    param([string]$KeyPath, [string]$Name)
    $bytes = [byte[]](Get-ItemProperty -LiteralPath $KeyPath -Name $Name -ErrorAction Stop).$Name
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join ' ')
}

$classRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e96c-e325-11ce-bfc1-08002be10318}'
$candidates = @()
foreach ($dir in Get-ChildItem -LiteralPath $classRoot -ErrorAction Stop) {
    if ($dir.PSChildName -notmatch '^\d{4}$') { continue }
    $props = Get-ItemProperty -LiteralPath $dir.PSPath -ErrorAction SilentlyContinue
    if ($props.DriverDesc -ne 'Realtek High Definition Audio') { continue }
    $powerPath = Join-Path $dir.PSPath 'PowerSettings'
    if (-not (Test-Path -LiteralPath $powerPath)) { continue }
    $candidates += [pscustomobject]@{
        Instance = $dir.PSChildName
        KeyPath = $powerPath
        DriverVersion = $props.DriverVersion
        InfPath = $props.InfPath
    }
}

if ($ClassInstance) {
    $selected = @($candidates | Where-Object { $_.Instance -eq $ClassInstance })
} else {
    $selected = $candidates
}
if ($selected.Count -ne 1) {
    $found = if ($candidates.Count) { ($candidates | ForEach-Object { $_.Instance }) -join ', ' } else { '(none)' }
    throw "Expected exactly one Realtek High Definition Audio PowerSettings instance. Found: $found. Use -ClassInstance 0002 to select one."
}
$target = $selected[0]
$powerKey = $target.KeyPath

Write-Log ("Target instance: {0}; driver: {1}; INF: {2}" -f $target.Instance, $target.DriverVersion, $target.InfPath)
$beforeC = Read-HexBytes $powerKey 'ConservationIdleTime'
$beforeP = Read-HexBytes $powerKey 'PerformanceIdleTime'
$idleState = Read-HexBytes $powerKey 'IdlePowerState'
Write-Log ("Before: ConservationIdleTime=$beforeC; PerformanceIdleTime=$beforeP; IdlePowerState=$idleState")

$classRegRoot = 'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e96c-e325-11ce-bfc1-08002be10318}'
$regPath = $classRegRoot + '\' + $target.Instance + '\PowerSettings'
$backupReg = Join-Path $backupDir 'realtek-power-settings-before.reg'
& reg.exe export $regPath $backupReg /y | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "Registry export failed: $regPath"
}

$before = [ordered]@{
    Time = (Get-Date -Format o)
    ClassInstance = $target.Instance
    DriverVersion = $target.DriverVersion
    InfPath = $target.InfPath
    Mode = $Mode
    ConservationIdleTime = $beforeC
    PerformanceIdleTime = $beforeP
    IdlePowerState = $idleState
}
$before | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $backupDir 'before.json') -Encoding UTF8

if ($Mode -eq 'Extended') {
    $bytes = [byte[]](0xFF,0xFF,0xFF,0xFF)
    $expected = 'ff ff ff ff'
} else {
    $bytes = [byte[]](0,0,0,0)
    $expected = '00 00 00 00'
}

Set-ItemProperty -LiteralPath $powerKey -Name 'ConservationIdleTime' -Value $bytes -Type Binary
Set-ItemProperty -LiteralPath $powerKey -Name 'PerformanceIdleTime' -Value $bytes -Type Binary

Start-Sleep -Seconds 2
$afterC = Read-HexBytes $powerKey 'ConservationIdleTime'
$afterP = Read-HexBytes $powerKey 'PerformanceIdleTime'
Write-Log ("After readback: ConservationIdleTime=$afterC; PerformanceIdleTime=$afterP; IdlePowerState=$idleState")
if ($afterC -ne $expected -or $afterP -ne $expected) {
    throw "Readback does not match expected value $expected. Check whether another program is rewriting it."
}

$after = [ordered]@{
    Time = (Get-Date -Format o)
    ClassInstance = $target.Instance
    DriverVersion = $target.DriverVersion
    Mode = $Mode
    ConservationIdleTime = $afterC
    PerformanceIdleTime = $afterP
    IdlePowerState = $idleState
}
$after | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $backupDir 'after.json') -Encoding UTF8
Write-Log ("Done. Backup: " + $backupDir)
Write-Output ("Backup: " + $backupDir)
