# Read-only incident summary and optional local observation. No packet payloads or identifiers.
[CmdletBinding()]
param(
    [ValidateRange(1,30)][int]$Days = 7,
    [ValidateRange(0,5760)][int]$Samples = 0,
    [ValidateRange(5,3600)][int]$Interval = 60,
    [string]$SourceAdapter,
    [string]$TargetAdapter
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Recovery.ps1" -Action Status -SourceAdapter $SourceAdapter -TargetAdapter $TargetAdapter | Out-Null
$source = Resolve-Adapter $SourceAdapter @(1,9)
$target = Resolve-Adapter $TargetAdapter @(14)
$since = (Get-Date).AddDays(-$Days)
function Get-Count($channel,$ids,$pattern) {
    try {
        $log = Get-WinEvent -ListLog $channel
        if (!$log.IsEnabled) { return 'Disabled' }
        $events = Get-WinEvent -FilterHashtable @{LogName=$channel;Id=$ids;StartTime=$since}
        return @($events | Where-Object { $_.ToXml() -match $pattern }).Count
    } catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { return 0 }
        return 'Unavailable'
    }
}
$guid = [regex]::Escape($source.InterfaceGuid.ToString().Trim('{}'))
$mac = $source.MacAddress -replace '[:-]',''
$dhcp = 'Microsoft-Windows-Dhcp-Client/Admin'
if (!$mac) { throw 'No se pudo identificar el Wi-Fi para leer los eventos DHCP.' }
$device = "$guid|$mac"
$history = @((Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).History |
    Where-Object { $_ -and ([datetimeoffset]::Parse(($_ -split ' ')[0])).LocalDateTime -ge $since })
[pscustomobject]@{
    FromLocal=$since.ToString('s')
    Rejected=Get-Count $dhcp 1002 $device
    RenewalFailed=Get-Count $dhcp 1003 $device
    Disassociations=Get-Count 'Microsoft-Windows-WLAN-AutoConfig/Operational' 8003 $guid
    Attempts=@($history | Where-Object { $_ -match ' Attempt ' }).Count
    StoredTransitions=$history.Count
    Status=(Show-Status).Monitor.Status
}
if (!$Samples) { return }
$config = Get-LocalConfig
for ($i=0; $i -lt $Samples; $i++) {
    if ($i) { Start-Sleep -Seconds $Interval }
    $internet = & $scriptFile -Config $config -Inspect
    $local = if ($isAdmin) { & $scriptFile -Config $config -CheckSharing }
    $stats = Get-NetAdapterStatistics -Name $target.Name
    [pscustomobject]@{Utc=[DateTime]::UtcNow.ToString('o'); Source=$internet; Sharing=$local
        Received=$stats.ReceivedBytes; Sent=$stats.SentBytes}
}
