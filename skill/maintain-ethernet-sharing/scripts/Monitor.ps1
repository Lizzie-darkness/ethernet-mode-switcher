# Windows PowerShell 5.1. The scheduled task supplies a local configuration snapshot.
param([Parameter(Mandatory)]$Config, [switch]$Inspect, [switch]$CheckSharing)
$ErrorActionPreference = 'Stop'
$stateKey = 'HKLM:\SOFTWARE\EthernetModeSwitcherWifiRecovery'
$wifi = $Config.Source
$lan = $Config.Target
$system = Join-Path $env:SystemRoot 'System32'

function Test-Sharing {
    $ports = @(Get-NetAdapter -Physical)
    $src = @($ports | Where-Object Name -eq $wifi)
    $dst = @($ports | Where-Object Name -eq $lan)
    if ($src.Count -ne 1 -or $dst.Count -ne 1 -or
        $src[0].InterfaceGuid -ne $Config.SourceId -or $dst[0].InterfaceGuid -ne $Config.TargetId -or
        $dst[0].Status -ne 'Up' -or $src[0].Status -notin 'Up','Disconnected') { return $false }
    if ((Get-NetIPInterface -InterfaceAlias $wifi -AddressFamily IPv4).Dhcp -ne 'Enabled' -or
        (Get-NetIPInterface -InterfaceAlias $lan -AddressFamily IPv4).Dhcp -ne 'Disabled') { return $false }
    if (!(Get-NetIPAddress -InterfaceAlias $lan -AddressFamily IPv4 -AddressState Preferred -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -eq '192.168.137.1' -and $_.PrefixLength -eq 24 })) { return $false }
    if (Get-NetRoute -InterfaceAlias $lan -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue) { return $false }
    return [bool](Get-Pair)
}

function Get-Pair {
    $ics = New-Object -ComObject HNetCfg.HNetShare
    $pair = @{}
    foreach ($conn in $ics.EnumEveryConnection()) {
        $name = $ics.NetConnectionProps($conn).Name
        $cfg = $ics.INetSharingConfigurationForINetConnection($conn)
        if (!$cfg.SharingEnabled) { continue }
        if ($name -notin $wifi,$lan) { return }
        $pair[$name] = $cfg
    }
    if ($pair.Count -eq 2 -and $pair[$wifi].SharingConnectionType -eq 0 -and
        $pair[$lan].SharingConnectionType -eq 1) { return $pair }
}

function Get-LocalHealth {
    $svc = Get-CimInstance Win32_Service -Filter "Name='SharedAccess'"
    if (!$svc) { return 'Skip' }
    if ($svc.StartMode -eq 'Disabled') { return 'Skip' }
    if ($svc.State -eq 'Stopped') { return 'StoppedICS' }
    if ($svc.State -ne 'Running') { return 'Skip' }
    $ports = @(Get-NetUDPEndpoint -ErrorAction Stop | Where-Object {
        $_.OwningProcess -eq $svc.ProcessId -and $_.LocalAddress -in '192.168.137.1','0.0.0.0'
    } | Select-Object -ExpandProperty LocalPort)
    if (67 -notin $ports -and 53 -notin $ports) { return 'MissingPorts' }
    if (67 -notin $ports) { return 'MissingDHCP' }
    if (53 -notin $ports) { return 'MissingDNS' }
    return 'Online'
}

function Repair-Local($fault) {
    if ($fault -eq 'StoppedICS') {
        Start-Service SharedAccess
        Start-Sleep -Seconds 8
        if (!(Test-Sharing)) { return 'Changed' }
        $fault = Get-LocalHealth
    }
    if ($fault -ne 'MissingPorts') { return $fault }
    if (!(Test-Sharing) -or (Get-Health) -ne 'MissingPorts') { return 'Changed' }
    $pair = Get-Pair
    if (!$pair) { return 'Changed' }
    try {
        $pair[$lan].DisableSharing()
        $pair[$wifi].DisableSharing()
    } finally {
        try { if (!$pair[$wifi].SharingEnabled) { $pair[$wifi].EnableSharing(0) } }
        finally { if (!$pair[$lan].SharingEnabled) { $pair[$lan].EnableSharing(1) } }
    }
    Start-Service SharedAccess
    Start-Sleep -Seconds 8
    if (!(Test-Sharing)) { return 'CheckRoles' }
    return Get-Health
}

function Get-RouteFault($index,$best,$defaults) {
    if (!$best) { return 'NoLeaseOrRoute' }
    if ($best.InterfaceIndex -eq $index) { return }
    # Preserve intentional VPN and host routes. Only act on a failed preferred gateway.
    if ($best.DestinationPrefix -eq '0.0.0.0/0' -and $defaults.Count -eq 1 -and
        $null -ne $best.InterfaceMetric -and $null -ne $best.RouteMetric) {
        $gw = $defaults[0]
        $cost = [int]$gw.RouteMetric + $gw.InterfaceMetric
        if ($gw.NextHop -and $gw.NextHop -ne '0.0.0.0' -and $null -ne $gw.InterfaceMetric -and
            $null -ne $gw.RouteMetric -and $cost -lt ([int]$best.RouteMetric + $best.InterfaceMetric)) {
            $peer = Get-NetNeighbor -InterfaceIndex $index -IPAddress $gw.NextHop -ErrorAction SilentlyContinue
            if ($gw.State -eq 'Dead' -or $peer.State -in 'Unreachable','Incomplete') { return 'GatewayDown' }
        }
    }
    return 'OtherRoute'
}

function Get-Health {
    $adapter = Get-NetAdapter -Name $wifi
    if ($adapter.InterfaceGuid -ne $Config.SourceId) { return 'Skip' }
    if ($adapter.Status -eq 'Disconnected') {
        & "$system\netsh.exe" wlan show profile "name=$($Config.Profile)" "interface=$wifi" | Out-Null
        if ($LASTEXITCODE -ne 0) { return 'MissingProfile' }
        return 'Disconnected'
    }
    $radio = & "$system\netsh.exe" wlan show interfaces
    $names = @($radio | ForEach-Object { if ($_ -match '^\s*SSID\s*:\s*(.+)$') { $Matches[1].Trim() } })
    if ($adapter.Status -ne 'Up' -or $names.Count -ne 1 -or $names[0] -cne $Config.Profile -or
        !($radio -match [regex]::Escape(([string]$Config.SourceId).Trim('{}')))) { return 'Skip' }
    $addr = Get-NetIPAddress -InterfaceAlias $wifi -AddressFamily IPv4 -AddressState Preferred -ErrorAction SilentlyContinue |
        Where-Object { $_.PrefixOrigin -eq 'Dhcp' -and $_.IPAddress -notlike '169.254.*' } |
        Select-Object -First 1 -ExpandProperty IPAddress
    $defaults = @(Get-NetRoute -InterfaceAlias $wifi -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
    if (!$addr -or !$defaults.Count) { return 'NoLeaseOrRoute' }
    $route = Find-NetRoute -RemoteIPAddress 1.1.1.1 -ErrorAction SilentlyContinue |
        Where-Object { $_.PSObject.Properties['NextHop'] }
    $fault = Get-RouteFault $adapter.ifIndex $route $defaults
    if ($fault) { return $fault }
    # Pin the probes to Wi-Fi. A working numeric URL alone is ambiguous.
    foreach ($url in 'https://www.google.com/generate_204','https://www.microsoft.com/','https://1.1.1.1/cdn-cgi/trace') {
        $code = & "$system\curl.exe" -q -4 -I --noproxy '*' --interface $addr --connect-timeout 3 --max-time 5 -s -o NUL -w '%{http_code}' $url
        if ($LASTEXITCODE -eq 0 -and $code -match '^2\d\d$') {
            if ($url -like 'https://1.1.1.1/*') { return 'DnsOrPortal' }
            if ($Inspect) { return 'Online' }
            return Get-LocalHealth
        }
    }
    return 'Offline'
}

function Get-Decision($health,$minutes,$stage=0) {
    if ($health -notin 'GatewayDown','Disconnected','NoLeaseOrRoute','Offline','StoppedICS','MissingPorts') { return 'Idle' }
    if ($minutes -lt 2) { return 'Wait' }
    if ($health -in 'StoppedICS','MissingPorts') {
        if ($minutes -lt 5 -or $stage -ge 2) { return 'Wait' }
        return 'Repair'
    }
    # After the first pair, retry at +5 and +10 min, then space out profile-only retries.
    if ($stage -ge 2 -and $minutes -lt 5) { return 'Wait' }
    if ($stage -ge 4 -and $minutes -lt 10) { return 'Wait' }
    if ($health -eq 'Disconnected') { return 'Connect' }
    if ($stage -ge 3) { return 'Reconnect' }
    if ($stage -ge 1 -or $health -eq 'GatewayDown') { return 'Restart' }
    if ($health -eq 'Offline') { return 'Reconnect' }
    return 'Renew'
}

# Recheck in this run. A transient loss or a different cause cancels the action.
function Confirm-Fault($expected) {
    foreach ($sample in 2,3) {
        Start-Sleep -Seconds 5
        if (!(Test-Sharing) -or (Get-Health) -ne $expected) { return $false }
    }
    return $true
}

function Save-State($count,$last,$detail) {
    $record = [ordered]@{Failures=$count; LastAttempt=$last; Status=$detail; Checked=[DateTime]::UtcNow.ToString('o')
        Stage=$stage; Group=$group; LastICS=$lastICS}
    Set-ItemProperty -LiteralPath $stateKey -Name State -Value ($record | ConvertTo-Json -Compress)
    if ($detail -ne $previousStatus) {
        $log = @((Get-ItemProperty -LiteralPath $stateKey -ErrorAction SilentlyContinue).History |
            Where-Object { $_ } | Select-Object -Last 511)
        $log += "$($record.Checked) $detail"
        Set-ItemProperty -LiteralPath $stateKey -Name History -Type MultiString -Value $log
    }
}

function Invoke-Renew {
    & "$system\ipconfig.exe" /renew $wifi | Out-Null
    Start-Sleep -Seconds 8
}

function Invoke-Reconnect {
    & "$system\netsh.exe" wlan connect "name=$($Config.Profile)" "interface=$wifi" | Out-Null
}

function Invoke-Disconnect {
    & "$system\netsh.exe" wlan disconnect "interface=$wifi" | Out-Null
    Start-Sleep -Seconds 3
}

function Reset-Radio {
    $port = Get-NetAdapter -Name $wifi -Physical
    if ($port.InterfaceGuid -ne $Config.SourceId -or $port.Status -ne 'Up') { return }
    Restart-NetAdapter -InputObject $port -Confirm:$false
    Start-Sleep -Seconds 8
}

function Invoke-Monitor {
    $prev = (Get-ItemProperty -LiteralPath $stateKey -ErrorAction SilentlyContinue).State
    $last = $lastICS = 0L
    $count = $stage = 0
    $previousStatus = $group = ''
    if ($prev) {
        $record = $prev | ConvertFrom-Json
        $last = [long]$record.LastAttempt
        $lastICS = [long]$record.LastICS
        $previousStatus = $record.Status
        $stage = [int]$record.Stage
        $group = $record.Group
        $age = ([DateTime]::UtcNow - ([datetime]$record.Checked).ToUniversalTime()).TotalMinutes
        if ($age -ge 0 -and $age -lt 4) { $count = [int]$record.Failures }
    }
    try {
        if (!(Test-Sharing)) { Save-State 0 $last 'Inactive'; return }
        $health = Get-Health
        $kind = if ($health -in 'MissingPorts','StoppedICS') { 'ICS' } else { 'WiFi' }
        if ($group -ne $kind -or $health -eq 'Online') { $count = $stage = 0 }
        if ($health -in 'MissingProfile','Skip','OtherRoute','DnsOrPortal') { $count = 0 }
        $group = $kind
        $now = [DateTime]::UtcNow.Ticks
        $limit = if ($kind -eq 'ICS') { $lastICS } else { $last }
        $decision = Get-Decision $health (($now-$limit)/[TimeSpan]::TicksPerMinute) $stage
        if ($decision -eq 'Idle') { Save-State 0 $last $health; return }
        if ($decision -eq 'Wait') { Save-State ($count+1) $last $health; return }
        if (!(Confirm-Fault $health)) { Save-State 0 $last 'Changed'; return }
        $now = [DateTime]::UtcNow.Ticks
        if ($decision -eq 'Repair') { $lastICS = $now; $stage = 2 }
        else { $last = $now; $stage = [Math]::Min(4,$stage+1) }
        Save-State 0 $last "Attempt $health"
        if ($decision -eq 'Repair') {
            Save-State 0 $last ("ICS " + (Repair-Local $health))
            return
        }
        if ($decision -eq 'Renew') {
            Invoke-Renew
            if (!(Test-Sharing)) { Save-State 0 $last 'Changed'; return }
            $next = Get-Health
            if ($next -notin 'GatewayDown','Disconnected','NoLeaseOrRoute','Offline') { Save-State 0 $last "Renew $next"; return }
            if (!(Test-Sharing) -or (Get-Health) -ne $next) { Save-State 0 $last 'Changed'; return }
            if ($next -ne 'Disconnected') { Invoke-Disconnect }
        }
        if ($decision -eq 'Reconnect') {
            if (!(Test-Sharing)) { Save-State 0 $last 'Changed'; return }
            Invoke-Disconnect
        }
        if ($decision -eq 'Restart') { Reset-Radio }
        if (!(Test-Sharing)) { Save-State 0 $last 'Changed'; return }
        $next = Get-Health
        if ($decision -eq 'Restart' -and $next -in 'GatewayDown','NoLeaseOrRoute','Offline' -and
            (Test-Sharing) -and (Get-Health) -eq $next) {
            Invoke-Disconnect
            $next = Get-Health
        }
        if ($next -eq 'Disconnected' -and (Test-Sharing)) {
            Invoke-Reconnect
            foreach ($delay in 3,12) {
                Start-Sleep -Seconds $delay
                if (!(Test-Sharing)) { Save-State 0 $last 'Changed'; return }
                $next = Get-Health
                if ($next -eq 'Online') { break }
            }
        }
        $actionName = if ($decision -eq 'Restart') { 'Restart' } else { 'Reconnect' }
        if ($next -eq 'Online') { $stage = 0 }
        Save-State 0 $last "$actionName $next"
    } catch {
        Save-State 0 $last 'Error'
        throw
    }
}

if ($Inspect) { Get-Health; return }
if ($CheckSharing) { (Test-Sharing) -and ((Get-LocalHealth) -eq 'Online'); return }
Invoke-Monitor
