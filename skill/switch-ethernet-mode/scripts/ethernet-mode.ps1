[CmdletBinding()]
param(
    [ValidateSet('Status', 'Receive', 'Share', 'Verify')]
    [string]$Action = 'Status',
    [string]$SourceAdapter,
    [string]$TargetAdapter,
    [switch]$Apply,
    [switch]$Elevate,
    [Parameter(DontShow = $true)]
    [string]$ResultPath
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (!$ResultPath) { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) }

function Resolve-Port([string]$AliasName, [int[]]$Media, [string]$Kind) {
    $ports = @(Get-NetAdapter -Physical | Where-Object {
        [int]$_.NdisPhysicalMedium -in $Media -and (!$AliasName -or $_.Name -eq $AliasName)
    })
    if ($ports.Count -ne 1 -or [WildcardPattern]::ContainsWildcardCharacters($ports[0].Name)) {
        throw "Selecciona un solo adaptador fisico de tipo $Kind mediante su nombre exacto."
    }
    return $ports[0].Name
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Quote-PowerShellLiteral {
    param([string]$Value)
    return "'" + $Value.Replace("'", "''") + "'"
}

function Invoke-ElevatedCopy {
    $temporaryResult = Join-Path ([IO.Path]::GetTempPath()) ('ethernet-mode-' + [guid]::NewGuid().ToString('N') + '.json')
    $command = '& ' + (Quote-PowerShellLiteral $PSCommandPath) +
        ' -Action ' + (Quote-PowerShellLiteral $Action) +
        ' -SourceAdapter ' + (Quote-PowerShellLiteral $SourceAdapter) +
        ' -TargetAdapter ' + (Quote-PowerShellLiteral $TargetAdapter) +
        ' -ResultPath ' + (Quote-PowerShellLiteral $temporaryResult)
    if ($Apply) { $command += ' -Apply' }

    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $process = Start-Process -FilePath 'powershell.exe' `
        -ArgumentList '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded `
        -Verb RunAs -WindowStyle Hidden -Wait -PassThru

    if ($process.ExitCode -ne 0) {
        throw "El proceso elevado terminó con código $($process.ExitCode). El UAC pudo haberse rechazado o la operación falló."
    }
    if (-not (Test-Path -LiteralPath $temporaryResult)) {
        throw 'El proceso elevado no devolvió un resultado.'
    }

    try { Get-Content -LiteralPath $temporaryResult -Raw -Encoding UTF8 }
    finally { Remove-Item -LiteralPath $temporaryResult -Force -ErrorAction SilentlyContinue }
}

function Get-IcsManager {
    return New-Object -ComObject HNetCfg.HNetShare
}

function Get-IcsConnection {
    param(
        [Parameter(Mandatory = $true)]$Manager,
        [Parameter(Mandatory = $true)][string]$Name
    )
    foreach ($connection in $Manager.EnumEveryConnection()) {
        if ($Manager.NetConnectionProps($connection).Name -eq $Name) { return $connection }
    }
    throw "No se encontró la conexión de red '$Name' en ICS."
}

function Get-ModeState {
    $sourceNetAdapter = Get-NetAdapter -Name $SourceAdapter -ErrorAction Stop
    $targetNetAdapter = Get-NetAdapter -Name $TargetAdapter -ErrorAction Stop
    $targetIpInterface = Get-NetIPInterface -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -ErrorAction Stop
    $targetAddresses = @(
        Get-NetIPAddress -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Sort-Object @{ Expression = { $_.IPAddress -like '169.254.*' } }, IPAddress
    )
    $targetRoutes = @(
        Get-NetRoute -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric
    )
    $targetDns = @((Get-DnsClientServerAddress -InterfaceAlias $TargetAdapter -AddressFamily IPv4).ServerAddresses)
    $profile = Get-NetConnectionProfile -InterfaceAlias $TargetAdapter -ErrorAction SilentlyContinue

    $ics = [ordered]@{
        Available = $false
        SourceEnabled = $false
        SourceRole = $null
        TargetEnabled = $false
        TargetRole = $null
        Error = $null
    }

    try {
        $manager = Get-IcsManager
        $sourceConnection = Get-IcsConnection -Manager $manager -Name $SourceAdapter
        $targetConnection = Get-IcsConnection -Manager $manager -Name $TargetAdapter
        $sourceConfiguration = $manager.INetSharingConfigurationForINetConnection($sourceConnection)
        $targetConfiguration = $manager.INetSharingConfigurationForINetConnection($targetConnection)
        $ics.Available = $true
        $ics.SourceEnabled = [bool]$sourceConfiguration.SharingEnabled
        $ics.TargetEnabled = [bool]$targetConfiguration.SharingEnabled
        if ($sourceConfiguration.SharingEnabled) {
            $ics.SourceRole = if ($sourceConfiguration.SharingConnectionType -eq 0) { 'Public' } else { 'Private' }
        }
        if ($targetConfiguration.SharingEnabled) {
            $ics.TargetRole = if ($targetConfiguration.SharingConnectionType -eq 0) { 'Public' } else { 'Private' }
        }
    }
    catch { $ics.Error = $_.Exception.Message }

    $addressStrings = @($targetAddresses | ForEach-Object { $_.IPAddress + '/' + $_.PrefixLength })
    $hasPrivateAddress = @($targetAddresses | Where-Object { $_.IPAddress -eq '192.168.137.1' -and $_.PrefixLength -eq 24 }).Count -gt 0
    $sharingConfirmed = $ics.SourceEnabled -and $ics.SourceRole -eq 'Public' -and $ics.TargetEnabled -and $ics.TargetRole -eq 'Private'

    if ($sharingConfirmed) { $mode = 'Share' }
    elseif (!$ics.Available -and (Test-IsAdministrator)) { $mode = 'Custom' }
    elseif ($ics.SourceEnabled -or $ics.TargetEnabled) { $mode = 'Custom' }
    elseif ($targetIpInterface.Dhcp.ToString() -eq 'Enabled') { $mode = 'Receive' }
    elseif ($hasPrivateAddress) { $mode = 'ShareUnconfirmed' }
    else { $mode = 'Custom' }

    [pscustomobject]@{
        Mode = $mode
        Source = [pscustomobject]@{
            Name = $SourceAdapter
            Status = $sourceNetAdapter.Status.ToString()
            LinkSpeed = $sourceNetAdapter.LinkSpeed
        }
        Target = [pscustomobject]@{
            Name = $TargetAdapter
            Status = $targetNetAdapter.Status.ToString()
            LinkSpeed = $targetNetAdapter.LinkSpeed
            Dhcp = $targetIpInterface.Dhcp.ToString()
            Addresses = $addressStrings
            Gateways = @($targetRoutes | ForEach-Object { $_.NextHop })
            Dns = $targetDns
            NetworkName = if ($profile) { $profile.Name } else { $null }
            IPv4Connectivity = if ($profile) { $profile.IPv4Connectivity.ToString() } else { $null }
        }
        Ics = [pscustomobject]$ics
        SharedAccessService = (Get-Service -Name SharedAccess).Status.ToString()
        IsAdministrator = Test-IsAdministrator
    }
}

function Disable-SelectedSharing {
    param([Parameter(Mandatory = $true)]$Manager)
    foreach ($adapterName in @($SourceAdapter, $TargetAdapter)) {
        $connection = Get-IcsConnection -Manager $Manager -Name $adapterName
        $configuration = $Manager.INetSharingConfigurationForINetConnection($connection)
        if ($configuration.SharingEnabled) { $configuration.DisableSharing() }
    }
}

function Set-ReceiveMode {
    $manager = Get-IcsManager
    Disable-SelectedSharing -Manager $manager
    Set-NetIPInterface -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -Dhcp Enabled
    Set-DnsClientServerAddress -InterfaceAlias $TargetAdapter -ResetServerAddresses
    Get-NetIPAddress -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.PrefixOrigin -eq 'Manual' } |
        Remove-NetIPAddress -Confirm:$false
    & ipconfig.exe /renew $TargetAdapter | Out-Null
    Start-Sleep -Seconds 2
}

function Set-PrivateAddress {
    $addresses = @(Get-NetIPAddress -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -ErrorAction SilentlyContinue)
    $keep = $false
    foreach ($address in $addresses) {
        if ($address.IPAddress -eq '192.168.137.1' -and $address.PrefixLength -eq 24 -and
            $address.AddressState -in 'Preferred','Tentative' -and !$address.SkipAsSource) {
            $keep = $true
        } else {
            $address | Remove-NetIPAddress -Confirm:$false
        }
    }
    if (!$keep) {
        New-NetIPAddress -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -IPAddress '192.168.137.1' -PrefixLength 24 | Out-Null
    }
}

function Set-ShareMode {
    $sourceNetAdapter = Get-NetAdapter -Name $SourceAdapter -ErrorAction Stop
    if ($sourceNetAdapter.Status -ne 'Up') { throw "El adaptador de origen '$SourceAdapter' no está conectado." }
    $sourceDefaultRoute = Get-NetRoute -InterfaceAlias $SourceAdapter -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue
    if (-not $sourceDefaultRoute) { throw "El adaptador de origen '$SourceAdapter' no tiene una ruta IPv4 predeterminada." }

    $manager = Get-IcsManager
    $sourceConnection = Get-IcsConnection -Manager $manager -Name $SourceAdapter
    $targetConnection = Get-IcsConnection -Manager $manager -Name $TargetAdapter
    Disable-SelectedSharing -Manager $manager

    Set-NetIPInterface -InterfaceAlias $TargetAdapter -AddressFamily IPv4 -Dhcp Disabled
    Set-PrivateAddress
    Set-DnsClientServerAddress -InterfaceAlias $TargetAdapter -ResetServerAddresses

    $sourceConfiguration = $manager.INetSharingConfigurationForINetConnection($sourceConnection)
    $targetConfiguration = $manager.INetSharingConfigurationForINetConnection($targetConnection)
    $sourceConfiguration.EnableSharing(0)
    $targetConfiguration.EnableSharing(1)
    Set-Service -Name SharedAccess -StartupType Manual
    Start-Service -Name SharedAccess
    Start-Sleep -Seconds 2
}

function Test-BoundHttp {
    param([string]$Address)
    if (-not $Address -or $Address -like '169.254.*') { return $false }
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if (-not $curl) { return $null }
    $body = & $curl.Source --interface $Address --connect-timeout 5 --max-time 10 -sS 'http://www.msftconnecttest.com/connecttest.txt' 2>$null
    return $LASTEXITCODE -eq 0 -and ($body -join "`n") -match 'Microsoft Connect Test'
}

function Test-CurrentMode {
    $state = Get-ModeState
    $checks = New-Object System.Collections.Generic.List[object]
    function Add-Check([string]$Name, [bool]$Passed, [string]$Detail) {
        $checks.Add([pscustomobject]@{ Name = $Name; Passed = $Passed; Detail = $Detail })
    }

    if ($state.Mode -eq 'Receive') {
        Add-Check 'ICS disabled' ($state.Ics.Available -and !$state.Ics.SourceEnabled -and !$state.Ics.TargetEnabled) $state.Ics.Error
        $usableAddress = @($state.Target.Addresses | Where-Object { $_ -notlike '169.254.*' }) | Select-Object -First 1
        Add-Check 'DHCP habilitado' ($state.Target.Dhcp -eq 'Enabled') $state.Target.Dhcp
        Add-Check 'Dirección IPv4 utilizable' ([bool]$usableAddress) (($state.Target.Addresses -join ', '))
        Add-Check 'Puerta de enlace' ($state.Target.Gateways.Count -gt 0) (($state.Target.Gateways -join ', '))
        Add-Check 'DNS asignado' ($state.Target.Dns.Count -gt 0) (($state.Target.Dns -join ', '))
        $boundAddress = if ($usableAddress) { ($usableAddress -split '/')[0] } else { $null }
        $http = Test-BoundHttp -Address $boundAddress
        Add-Check 'HTTP por Ethernet' ($http -eq $true) ($(if ($null -eq $http) { 'curl.exe no disponible' } else { $http.ToString() }))
    }
    elseif ($state.Mode -eq 'Share' -or $state.Mode -eq 'ShareUnconfirmed') {
        Add-Check 'Ethernet link' ($state.Target.Status -eq 'Up') $state.Target.Status
        Add-Check 'Private route' ($state.Target.Gateways.Count -eq 0 -and $state.Target.Dhcp -eq 'Disabled') $state.Target.Dhcp
        Add-Check 'IP privada 192.168.137.1/24' ($state.Target.Addresses -contains '192.168.137.1/24') (($state.Target.Addresses -join ', '))
        Add-Check 'ICS origen público' ($state.Ics.SourceEnabled -and $state.Ics.SourceRole -eq 'Public') ($state.Ics.SourceRole)
        Add-Check 'ICS Ethernet privado' ($state.Ics.TargetEnabled -and $state.Ics.TargetRole -eq 'Private') ($state.Ics.TargetRole)
        Add-Check 'Servicio SharedAccess' ($state.SharedAccessService -eq 'Running') $state.SharedAccessService
        $svc = Get-CimInstance Win32_Service -Filter "Name='SharedAccess'"
        $listening = @(Get-NetUDPEndpoint | Where-Object {
            $svc.State -eq 'Running' -and $_.OwningProcess -eq $svc.ProcessId -and
            $_.LocalAddress -in '192.168.137.1','0.0.0.0'
        } | Select-Object -ExpandProperty LocalPort)
        Add-Check 'DHCP de ICS (UDP 67)' (67 -in $listening) '192.168.137.1'
        Add-Check 'DNS de ICS (UDP 53)' (53 -in $listening) '192.168.137.1'
        $sourceAddress = Get-NetIPAddress -InterfaceAlias $SourceAdapter -AddressFamily IPv4 -AddressState Preferred -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '169.254.*' } |
            Select-Object -First 1 -ExpandProperty IPAddress
        $http = Test-BoundHttp -Address $sourceAddress
        Add-Check 'Internet en el origen' ($http -eq $true) ($(if ($null -eq $http) { 'curl.exe no disponible' } else { $http.ToString() }))
    }
    else { Add-Check 'Modo reconocido' $false ("Estado detectado: " + $state.Mode) }

    [pscustomobject]@{
        Action = 'Verify'
        Success = @($checks | Where-Object { -not $_.Passed }).Count -eq 0
        State = $state
        Checks = $checks
    }
}

$SourceAdapter = Resolve-Port $SourceAdapter @(1,9) 'Wi-Fi'
$TargetAdapter = Resolve-Port $TargetAdapter @(14) 'Ethernet'
if ($SourceAdapter -eq $TargetAdapter) { throw 'SourceAdapter y TargetAdapter deben ser distintos.' }
$requiresMutation = $Action -in @('Receive', 'Share')
if ($requiresMutation -and -not $Apply) {
    throw "La acción '$Action' modifica la red. Vuelve a ejecutarla con -Apply después de obtener confirmación explícita."
}

if (-not (Test-IsAdministrator) -and ($requiresMutation -or $Elevate)) {
    if (-not $Elevate) { throw 'La operación requiere permisos de administrador. Usa -Elevate para solicitar UAC.' }
    Invoke-ElevatedCopy
    return
}

switch ($Action) {
    'Status' { $result = [pscustomobject]@{ Action = 'Status'; Success = $true; State = Get-ModeState } }
    'Receive' {
        Set-ReceiveMode
        $result = [pscustomobject]@{ Action = 'Receive'; Success = $true; State = Get-ModeState }
    }
    'Share' {
        Set-ShareMode
        $result = [pscustomobject]@{ Action = 'Share'; Success = $true; State = Get-ModeState }
    }
    'Verify' { $result = Test-CurrentMode }
}

$json = $result | ConvertTo-Json -Depth 7
if ($ResultPath) { [IO.File]::WriteAllText($ResultPath, $json, (New-Object Text.UTF8Encoding($false))) }
else { $json }
exit 0
