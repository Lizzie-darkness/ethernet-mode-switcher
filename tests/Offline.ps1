# Pure simulation. No installation, external requests or adapter changes.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$folder = Join-Path $root 'skill\maintain-ethernet-sharing\scripts'
foreach ($file in Get-ChildItem "$root\skill" -Recurse -Filter *.ps1) {
    $errorsFound = $null
    $tokens = $null
    [void][Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errorsFound)
    if ($errorsFound) { throw $errorsFound[0] }
}
function Assert-Equal($actual,$expected) {
    if ($actual -cne $expected) { throw "Expected $expected, got $actual" }
}
function Get-NetAdapter {
    @(
        [pscustomobject]@{Name='Wireless 2'; NdisPhysicalMedium=9; InterfaceGuid='a'}
        [pscustomobject]@{Name='USB LAN'; NdisPhysicalMedium=14; InterfaceGuid='b'}
        [pscustomobject]@{Name='Dock'; NdisPhysicalMedium=14; InterfaceGuid='c'}
    )
}
function Get-ItemProperty { [pscustomobject]@{State=$null} }
function Get-ScheduledTask { return }
. "$folder\Recovery.ps1" -Action Status | Out-Null
Assert-Equal (Resolve-Adapter '' @(1,9)).Name 'Wireless 2'
Assert-Equal (Resolve-Adapter 'USB LAN' @(14)).Name 'USB LAN'
foreach ($bad in '','*','Missing','Wireless 2') {
    $refused = $false
    try { Resolve-Adapter $bad @(14) | Out-Null } catch { $refused = $true }
    Assert-Equal $refused $true
}
$sample = [pscustomobject]@{Source='Wireless 2';Target='USB LAN';Profile="Coffee's & (office)";SourceId='a';TargetId='b'}
function New-ScheduledTaskAction($Execute,$Argument,$WorkingDirectory) { $Argument }
$line = New-MonitorAction $sample
$command = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String(($line -split ' ')[-1]))
[void][scriptblock]::Create($command)
if ($command.Contains($sample.Profile)) { throw 'Profile was interpolated as code' }
& ([scriptblock]::Create($command.Substring(0,$command.IndexOf('& {')) + 'Assert-Equal $settings.Profile $sample.Profile'))
# Only load definitions. Exercise the real state machine with network actions stubbed out.
$body = Get-Content "$folder\Monitor.ps1" -Raw
$definitions = $body.Substring(0,$body.LastIndexOf('if ($Inspect)'))
. ([scriptblock]::Create($definitions)) -Config $sample
Assert-Equal (Get-Decision Online 4 30) Idle
Assert-Equal (Get-Decision Skip 4 30) Idle
Assert-Equal (Get-Decision Disconnected 3 15) Connect
Assert-Equal (Get-Decision Offline 4 14) Wait
Assert-Equal (Get-Decision NoLeaseOrRoute 2 20) Wait
Assert-Equal (Get-Decision NoLeaseOrRoute 3 20) Renew
function Test-Sharing { return $script:sharing }
function Get-Health { return $script:health }
function Set-ItemProperty($LiteralPath,$Name,$Value) { $script:saved = $Value }
function Get-ItemProperty { [pscustomobject]@{State=$script:saved} }
function Start-Sleep { }
# Keep any unmocked native commands out of reach.
$system = Join-Path $PSScriptRoot 'missing-test-tools'
function Invoke-Renew { $script:health='Online' }
function Invoke-Reconnect { $script:health='Online' }
$script:sharing = $false
$script:health = 'Offline'
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Status Inactive
$script:sharing = $true
Invoke-Monitor
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Failures 2
$script:health = 'Online'
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Failures 0
$script:health = 'NoLeaseOrRoute'
1..3 | ForEach-Object { Invoke-Monitor }
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Renew Online'
$script:health = 'Disconnected'
1..3 | ForEach-Object { Invoke-Monitor }
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Disconnected'
$script:saved = $null
1..3 | ForEach-Object { Invoke-Monitor }
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Reconnect Online'
$exe = Join-Path $root 'EthernetModeSwitcher.exe'
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
$stream = $assembly.GetManifestResourceStream('EthernetModeSwitcher.ethernet-mode.ps1')
try {
    $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($stream)
    Assert-Equal ([BitConverter]::ToString($hash).Replace('-','')) (Get-FileHash "$root\skill\switch-ethernet-mode\scripts\ethernet-mode.ps1").Hash
} finally { $stream.Dispose() }
Assert-Equal (Get-FileHash $exe).Hash ((Get-Content "$root\SHA256SUMS.txt" -Raw) -split ' ')[0]
'Offline checks passed'
