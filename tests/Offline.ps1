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
$longNames = [pscustomobject]@{Source=('Wi-Fi '+('a'*36));Target=('USB '+('b'*36));Profile=('x'*32)
    SourceId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; TargetId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'}
$longLine = New-MonitorAction $longNames
Assert-Equal ($longLine.Length -lt 31150) $true
$line = New-MonitorAction $sample
$command = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String(($line -split ' ')[-1]))
[void][scriptblock]::Create($command)
if ($command.Contains($sample.Profile)) { throw 'Profile was interpolated as code' }
& ([scriptblock]::Create($command.Substring(0,$command.IndexOf('& {')) + 'Assert-Equal $settings.Profile $sample.Profile'))
# Only load definitions. Exercise the real state machine with network actions stubbed out.
$body = Get-Content "$folder\Monitor.ps1" -Raw
$definitions = $body.Substring(0,$body.LastIndexOf('if ($Inspect)'))
. ([scriptblock]::Create($definitions)) -Config $sample
Assert-Equal (Get-Decision Online 30) Idle
Assert-Equal (Get-Decision Skip 30) Idle
Assert-Equal (Get-Decision Disconnected 2) Connect
Assert-Equal (Get-Decision Offline 1.99) Wait
Assert-Equal (Get-Decision NoLeaseOrRoute 1) Wait
Assert-Equal (Get-Decision NoLeaseOrRoute 2) Renew
# A fallback default only justifies resetting the preferred Wi-Fi after a gateway failure.
& {
    $preferred = [pscustomobject]@{InterfaceIndex=9; RouteMetric=0; InterfaceMetric=50; State='Alive'; NextHop='192.0.2.1'}
    $other = [pscustomobject]@{InterfaceIndex=12; RouteMetric=9000; InterfaceMetric=25; DestinationPrefix='0.0.0.0/0'}
    function Get-NetNeighbor($InterfaceIndex,$IPAddress) {
        Assert-Equal $InterfaceIndex 9
        Assert-Equal $IPAddress '192.0.2.1'
        [pscustomobject]@{State=$script:peer}
    }
    $script:peer='Unreachable'
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) GatewayDown
    $other.DestinationPrefix='1.1.1.1/32'
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) OtherRoute
    $other.DestinationPrefix='0.0.0.0/0'
    $other.RouteMetric=1
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) OtherRoute
    $other.RouteMetric=9000
    $script:peer='Incomplete'
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) GatewayDown
    $other.InterfaceMetric=$null
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) OtherRoute
    $other.InterfaceMetric=25
    $script:peer='Reachable'
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) OtherRoute
    $preferred.State='Dead'
    Assert-Equal (Get-RouteFault 9 $other @($preferred)) GatewayDown
    Assert-Equal (Get-RouteFault 9 $other @($preferred,$preferred)) OtherRoute
    Assert-Equal (Get-RouteFault 9 $null @($preferred)) NoLeaseOrRoute
    Assert-Equal (Get-RouteFault 9 $preferred @($preferred)) $null
}
Assert-Equal (Get-Decision GatewayDown 1.99) Wait
Assert-Equal (Get-Decision GatewayDown 2) Restart
Assert-Equal (Get-Decision GatewayDown 3 2) Wait
function Test-Sharing { return $script:sharing }
function Get-Health {
    $script:probes++
    if ($script:sequence.Count -gt 0) { return $script:sequence.Dequeue() }
    return $script:health
}
$script:sequence = New-Object System.Collections.Queue
function Set-ItemProperty($LiteralPath,$Name,$Value,$Type) {
    if ($Name -eq 'State') { $script:saved = $Value }
    if ($Name -eq 'History') { $script:history = $Value }
}
function Get-ItemProperty { [pscustomobject]@{State=$script:saved; History=$script:history} }
function Start-Sleep($Seconds) { $script:waits += $Seconds }
function Invoke-Disconnect { $script:health='Disconnected' }
function Reset-Radio { $script:resets++; $script:health='Disconnected' }
# Run the service and sharing repair code against fake COM roles only.
& {
    $script:started = $script:cycles = 0
    $script:sharing = $true
    $script:health = 'MissingPorts'
    function Start-Service { $script:started++ }
    function Get-LocalHealth { $script:localResult }
    function Get-Pair {
        if (!$script:hasPair) { return }
        $roles = @{}
        foreach ($alias in $wifi,$lan) {
            $item = [pscustomobject]@{SharingEnabled=$true}
            $item | Add-Member ScriptMethod DisableSharing { $this.SharingEnabled=$false; $script:cycles++ }
            $item | Add-Member ScriptMethod EnableSharing { $this.SharingEnabled=$true }
            $roles[$alias]=$item
        }
        $script:roles=$roles
        return $roles
    }
    $script:localResult='Online'
    Assert-Equal (Repair-Local StoppedICS) Online
    Assert-Equal $script:started 1
    Assert-Equal $script:cycles 0
    $script:localResult='MissingPorts'
    $script:hasPair=$false
    Assert-Equal (Repair-Local MissingPorts) Changed
    Assert-Equal $script:cycles 0
    $script:hasPair=$true
    Repair-Local StoppedICS | Out-Null
    Assert-Equal $script:cycles 2
    Assert-Equal $script:roles[$wifi].SharingEnabled $true
    Assert-Equal $script:roles[$lan].SharingEnabled $true
}
function Repair-Local($fault) { $script:repairs++; $script:health='Online'; return 'Online' }
# Keep any unmocked native commands out of reach.
$system = Join-Path $PSScriptRoot 'missing-test-tools'
function Invoke-Renew { $script:health='Online' }
function Invoke-Reconnect { $script:health='Online' }
$script:sharing = $false
$script:health = 'Offline'
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Status Inactive
$script:sharing = $true
# Two transient failures followed by a good sample must not trigger a repair.
$script:waits = $script:probes = 0
'Offline','Offline','Online' | ForEach-Object { $script:sequence.Enqueue($_) }
Invoke-Monitor
Assert-Equal $script:waits 10
Assert-Equal $script:probes 3
Assert-Equal ($script:saved | ConvertFrom-Json).Status Changed
$script:sequence.Enqueue('Offline')
$script:sequence.Enqueue('MissingPorts')
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Status Changed
$script:health = 'Online'
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Failures 0
$script:health = 'NoLeaseOrRoute'
$script:waits=0
Invoke-Monitor
Assert-Equal $script:waits 10
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Renew Online'
$script:health = 'Disconnected'
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Disconnected'
$script:saved = $null
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Reconnect Online'
# Treat faults on the two sides independently. One healthy UDP port is inconclusive.
Assert-Equal (Get-Decision StoppedICS 4.99) Wait
Assert-Equal (Get-Decision MissingPorts 5) Repair
Assert-Equal (Get-Decision MissingDNS 60) Idle
Assert-Equal (Get-Decision MissingDHCP 60) Idle
Assert-Equal (Get-Decision Offline 2) Reconnect
Assert-Equal (Get-Decision Offline 2 1) Restart
Assert-Equal (Get-Decision Offline 4.99 2) Wait
Assert-Equal (Get-Decision Offline 5 2) Restart
Assert-Equal (Get-Decision Disconnected 5 2) Connect
Assert-Equal (Get-Decision Disconnected 9.99 4) Wait
Assert-Equal (Get-Decision Disconnected 10 4) Connect
Assert-Equal (Get-Decision MissingPorts 90 2) Wait
Assert-Equal (Get-Decision Offline 90 2) Restart
Assert-Equal (Get-Decision OtherRoute 90) Idle
Assert-Equal (Get-Decision MissingProfile 90) Idle
Assert-Equal (Get-Decision DnsOrPortal 90) Idle
function Get-CimInstance { [pscustomobject]@{State=$script:service;ProcessId=25} }
function Get-NetUDPEndpoint {
    foreach ($port in $script:ports) {
        [pscustomobject]@{OwningProcess=25; LocalAddress='192.168.137.1'; LocalPort=$port}
    }
    [pscustomobject]@{OwningProcess=24; LocalAddress='0.0.0.0'; LocalPort=67}
    [pscustomobject]@{OwningProcess=25; LocalAddress='127.0.0.1'; LocalPort=53}
}
$script:service='Stopped'
Assert-Equal (Get-LocalHealth) StoppedICS
$script:service='Running'
$script:ports=@()
Assert-Equal (Get-LocalHealth) MissingPorts
$script:ports=53
Assert-Equal (Get-LocalHealth) MissingDHCP
$script:ports=67
Assert-Equal (Get-LocalHealth) MissingDNS
$script:ports=53,67
Assert-Equal (Get-LocalHealth) Online
$script:saved=$null
$script:repairs=$script:resets=0
$script:health='MissingPorts'
$script:waits = 0
Invoke-Monitor
Assert-Equal $script:waits 10
Assert-Equal $script:repairs 1
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'ICS Online'
$script:health='MissingPorts'
Invoke-Monitor
Assert-Equal $script:repairs 1
Assert-Equal $script:resets 0
$script:health='Online'
Invoke-Monitor
$script:health='Offline'
function Invoke-Renew { }
function Invoke-Reconnect { $script:health='Offline' }
Invoke-Monitor
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Reconnect Offline'
Invoke-Monitor
Assert-Equal $script:resets 0
$recorded=$script:saved | ConvertFrom-Json
$recorded.LastAttempt=[datetime]::UtcNow.AddMinutes(-2).Ticks
$script:saved=$recorded | ConvertTo-Json -Compress
Invoke-Monitor
Assert-Equal $script:resets 1
Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Restart Offline'
Assert-Equal ($script:history -join ',' -match 'Attempt MissingPorts') $true
# Reproduce the incident without cycling a live adapter.
& {
    $script:saved=$null
    $script:health='GatewayDown'
    $script:resets=$script:connections=$script:disconnects=$script:waits=0
    function Reset-Radio { $script:resets++ }
    function Invoke-Disconnect { $script:disconnects++; $script:health='Disconnected' }
    function Invoke-Reconnect { $script:connections++; $script:health='Online' }
    $script:sequence.Enqueue('GatewayDown')
    $script:sequence.Enqueue('GatewayDown')
    $script:sequence.Enqueue('OtherRoute')
    Invoke-Monitor
    Assert-Equal $script:resets 0
    $script:waits=0
    Invoke-Monitor
    Assert-Equal $script:waits 13
    Assert-Equal $script:resets 1
    Assert-Equal $script:disconnects 1
    Assert-Equal $script:connections 1
    Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Restart Online'
    $script:health='GatewayDown'
    Invoke-Monitor
    Assert-Equal $script:resets 1
    $script:saved=$null
    $script:health='GatewayDown'
    function Reset-Radio { $script:health='Online' }
    Invoke-Monitor
    Assert-Equal $script:disconnects 1
    Assert-Equal $script:connections 1
}
# The 19:32 incident had a valid Wi-Fi address and route. Simulate both settling times.
& {
    function Invoke-Renew { throw 'Offline must skip DHCP renewal' }
    function Invoke-Reconnect { $script:connections++; $script:health='Online' }
    function Invoke-Disconnect { $script:disconnects++; $script:health='Disconnected' }
    $script:connections=$script:disconnects=0
    $script:saved=$null
    $script:waits=0
    $script:health='Offline'
    Invoke-Monitor
    Assert-Equal $script:waits 13
    Assert-Equal $script:connections 1
    Assert-Equal $script:disconnects 1
    Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Reconnect Online'
    # A slow AP gets the remaining 12 seconds before we declare failure.
    $script:saved=$null
    $script:waits=0
    $script:health='Offline'
    function Invoke-Reconnect { $script:connections++; $script:sequence.Enqueue('NoLeaseOrRoute'); $script:health='Online' }
    Invoke-Monitor
    Assert-Equal $script:waits 25
    Assert-Equal $script:connections 2
    Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Reconnect Online'
}
# Replay Dec 31 with the actual v2.2.2 registry format. No adapter or registry calls.
& {
    function Advance-Clock($minutes) {
        $state=$script:saved | ConvertFrom-Json
        $state.LastAttempt=[datetime]::UtcNow.AddMinutes(-$minutes).Ticks
        $script:saved=$state | ConvertTo-Json -Compress
    }
    $script:saved=$null
    $script:resets=$script:connections=0
    $script:health='GatewayDown'
    $script:after='NoLeaseOrRoute'
    function Reset-Radio { $script:resets++; $script:health='Disconnected' }
    function Invoke-Reconnect { $script:connections++; $script:health=$script:after }
    function Invoke-Disconnect { $script:health='Disconnected' }
    Invoke-Monitor
    Advance-Clock 3
    $script:after='Offline'
    Invoke-Monitor
    Assert-Equal ($script:saved | ConvertFrom-Json).Stage 2
    Assert-Equal $script:resets 2
    Advance-Clock 4.9
    $script:health='GatewayDown'
    Invoke-Monitor
    Assert-Equal $script:resets 2
    Advance-Clock 5
    $script:health='OtherRoute'
    Invoke-Monitor
    Assert-Equal $script:resets 2
    $script:health='GatewayDown'
    $script:sequence.Enqueue('GatewayDown')
    $script:sequence.Enqueue('GatewayDown')
    $script:sequence.Enqueue('Online')
    Invoke-Monitor
    Assert-Equal $script:resets 2
    $script:waits=0
    Invoke-Monitor
    Assert-Equal $script:resets 3
    Assert-Equal $script:connections 3
    Assert-Equal ($script:saved | ConvertFrom-Json).Stage 3
    Advance-Clock 4.9
    Invoke-Monitor
    Assert-Equal $script:connections 3
    Advance-Clock 5
    Invoke-Monitor
    Assert-Equal $script:connections 4
    Assert-Equal ($script:saved | ConvertFrom-Json).Stage 4
    Advance-Clock 9.9
    Invoke-Monitor
    Assert-Equal $script:connections 4
    Advance-Clock 60
    $script:health='Disconnected'
    $script:after='Online'
    Invoke-Monitor
    Assert-Equal $script:resets 3
    Assert-Equal $script:connections 5
    Assert-Equal ($script:saved | ConvertFrom-Json).Stage 0
    Assert-Equal ($script:saved | ConvertFrom-Json).Status 'Reconnect Online'
}
$exe = Join-Path $root 'EthernetModeSwitcher.exe'
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe))
$stream = $assembly.GetManifestResourceStream('EthernetModeSwitcher.ethernet-mode.ps1')
try {
    $hash = [Security.Cryptography.SHA256]::Create().ComputeHash($stream)
    Assert-Equal ([BitConverter]::ToString($hash).Replace('-','')) (Get-FileHash "$root\skill\switch-ethernet-mode\scripts\ethernet-mode.ps1").Hash
} finally { $stream.Dispose() }
Assert-Equal (Get-FileHash $exe).Hash ((Get-Content "$root\SHA256SUMS.txt" -Raw) -split ' ')[0]
# Exercise the actual IPv4 helper without touching the network.
& {
    $engine = Get-Content "$root\skill\switch-ethernet-mode\scripts\ethernet-mode.ps1" -Raw -Encoding UTF8
    $first = $engine.IndexOf('function Set-PrivateAddress')
    . ([scriptblock]::Create($engine.Substring($first,$engine.IndexOf('function Set-ShareMode')-$first)))
    $TargetAdapter = 'USB LAN'
    $script:changes = @()
    function Get-NetIPAddress { $script:addresses }
    function Remove-NetIPAddress { process { $script:changes += "remove $($_.IPAddress)" } }
    function New-NetIPAddress($InterfaceAlias,$AddressFamily,$IPAddress,$PrefixLength) {
        $script:changes += "add $InterfaceAlias $IPAddress/$PrefixLength"
    }
    $script:addresses = [pscustomobject]@{IPAddress='192.168.137.1';PrefixLength=24;AddressState='Preferred';SkipAsSource=$false}
    Set-PrivateAddress
    Assert-Equal $script:changes.Count 0
    $script:addresses.PrefixLength = 16
    Set-PrivateAddress
    Assert-Equal ($script:changes -join ',') 'remove 192.168.137.1,add USB LAN 192.168.137.1/24'
    $script:addresses = @()
    $script:changes = @()
    Set-PrivateAddress
    Assert-Equal ($script:changes -join ',') 'add USB LAN 192.168.137.1/24'
}
'Offline checks passed'
