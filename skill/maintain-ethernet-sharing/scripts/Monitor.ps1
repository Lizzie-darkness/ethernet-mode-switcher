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
    if ((Get-Service SharedAccess).Status -ne 'Running') { return $false }
    $manager = New-Object -ComObject HNetCfg.HNetShare
    $roles = @{}
    foreach ($conn in $manager.EnumEveryConnection()) {
        $name = $manager.NetConnectionProps($conn).Name
        if ($name -in $wifi,$lan) {
            $cfg = $manager.INetSharingConfigurationForINetConnection($conn)
            if ($cfg.SharingEnabled) { $roles[$name] = $cfg.SharingConnectionType }
        }
    }
    return ($roles.ContainsKey($wifi) -and $roles.ContainsKey($lan) -and $roles[$wifi] -eq 0 -and $roles[$lan] -eq 1)
}

function Get-Health {
    $adapter = Get-NetAdapter -Name $wifi
    if ($adapter.Status -eq 'Disconnected') { return 'Disconnected' }
    $radio = & "$system\netsh.exe" wlan show interfaces
    $names = @($radio | ForEach-Object { if ($_ -match '^\s*SSID\s*:\s*(.+)$') { $Matches[1].Trim() } })
    if ($adapter.Status -ne 'Up' -or $names.Count -ne 1 -or $names[0] -cne $Config.Profile) { return 'Skip' }
    $addr = Get-NetIPAddress -InterfaceAlias $wifi -AddressFamily IPv4 -AddressState Preferred -ErrorAction SilentlyContinue |
        Where-Object { $_.PrefixOrigin -eq 'Dhcp' -and $_.IPAddress -notlike '169.254.*' } |
        Select-Object -First 1 -ExpandProperty IPAddress
    if (!$addr -or !(Get-NetRoute -InterfaceAlias $wifi -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)) { return 'NoLeaseOrRoute' }
    foreach ($url in 'https://www.microsoft.com/','https://1.1.1.1/cdn-cgi/trace') {
        $code = & "$system\curl.exe" -q -4 -I --noproxy '*' --interface $addr --connect-timeout 4 --max-time 7 -s -o NUL -w '%{http_code}' $url
        if ($LASTEXITCODE -eq 0 -and $code -match '^[23]\d\d$') { return 'Online' }
    }
    return 'Offline'
}

function Get-Decision($health,$count,$minutes) {
    if ($health -in 'Skip','Online') { return 'Idle' }
    if ($health -notin 'Disconnected','NoLeaseOrRoute','Offline') { return 'Idle' }
    if ($minutes -lt 15 -or $count -lt 3) { return 'Wait' }
    if ($health -eq 'Disconnected') { return 'Connect' }
    return 'Renew'
}

function Save-State($count,$last,$detail) {
    $record = [ordered]@{Failures=$count; LastAttempt=$last; Status=$detail; Checked=[DateTime]::UtcNow.ToString('o')}
    Set-ItemProperty -LiteralPath $stateKey -Name State -Value ($record | ConvertTo-Json -Compress)
}

function Invoke-Renew {
    & "$system\ipconfig.exe" /renew $wifi | Out-Null
    Start-Sleep -Seconds 8
}

function Invoke-Reconnect {
    & "$system\netsh.exe" wlan connect "name=$($Config.Profile)" "interface=$wifi" | Out-Null
    Start-Sleep -Seconds 15
}

function Invoke-Monitor {
    $prev = (Get-ItemProperty -LiteralPath $stateKey -ErrorAction SilentlyContinue).State
    $last = 0L
    $count = 0
    if ($prev) {
        $record = $prev | ConvertFrom-Json
        $last = [long]$record.LastAttempt
        if (([DateTime]::UtcNow - [DateTime]::Parse($record.Checked).ToUniversalTime()).TotalMinutes -lt 4) {
            $count = [int]$record.Failures
        }
    }
    if (!(Test-Sharing)) { Save-State 0 $last 'Inactive'; return }
    $health = Get-Health
    $now = [DateTime]::UtcNow.Ticks
    $decision = Get-Decision $health ($count+1) (($now-$last)/600000000)
    if ($decision -eq 'Idle') { Save-State 0 $last $health; return }
    if ($decision -eq 'Wait') { Save-State ($count+1) $last $health; return }
    if (!(Test-Sharing) -or (Get-Health) -ne $health) { Save-State 0 $last 'Changed'; return }
    Save-State 0 $now "Attempt $health"
    if ($decision -eq 'Renew') {
        Invoke-Renew
        $next = Get-Health
        if ($next -in 'Online','Skip') { Save-State 0 $now "Renew $next"; return }
        if (!(Test-Sharing) -or (Get-Health) -ne $next) { return }
        if ($next -ne 'Disconnected') {
            & "$system\netsh.exe" wlan disconnect "interface=$wifi" | Out-Null
            Start-Sleep -Seconds 3
        }
    }
    if (!(Test-Sharing) -or (Get-Health) -ne 'Disconnected') { return }
    Invoke-Reconnect
    Save-State 0 $now ("Reconnect " + (Get-Health))
}

if ($CheckSharing) { Test-Sharing; return }
if ($Inspect) { Get-Health; return }
Invoke-Monitor
